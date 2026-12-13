//go:build integration

package events

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/nats-io/nats.go/jetstream"
	"github.com/testcontainers/testcontainers-go"
	tcnats "github.com/testcontainers/testcontainers-go/modules/nats"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

func TestPublishOrderCreatedIsDeduplicated(t *testing.T) {
	ctx := context.Background()
	ctr, err := tcnats.Run(ctx, "nats:2.11-alpine")
	if err != nil {
		t.Fatalf("start nats: %v", err)
	}
	t.Cleanup(func() { _ = testcontainers.TerminateContainer(ctr) })
	url, err := ctr.ConnectionString(ctx)
	if err != nil {
		t.Fatal(err)
	}

	pub, err := Connect(ctx, url)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	defer pub.Close()
	if err := pub.Ping(ctx); err != nil {
		t.Fatalf("ping: %v", err)
	}

	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1001", Quantity: 1, UnitPriceCents: 8900},
	}}, time.Now())
	for range 3 { // simulated retries
		if err := pub.PublishOrderCreated(ctx, o); err != nil {
			t.Fatalf("publish: %v", err)
		}
	}

	stream, err := pub.js.Stream(ctx, StreamName)
	if err != nil {
		t.Fatal(err)
	}
	info, _ := stream.Info(ctx)
	if info.State.Msgs != 1 {
		t.Fatalf("expected 1 message after de-duplication, got %d", info.State.Msgs)
	}

	cons, err := stream.CreateConsumer(ctx, jetstream.ConsumerConfig{AckPolicy: jetstream.AckExplicitPolicy})
	if err != nil {
		t.Fatal(err)
	}
	msg, err := cons.Next(jetstream.FetchMaxWait(5 * time.Second))
	if err != nil {
		t.Fatalf("fetch: %v", err)
	}
	var ev Envelope[OrderCreated]
	if err := json.Unmarshal(msg.Data(), &ev); err != nil {
		t.Fatal(err)
	}
	if ev.Data.OrderID != o.ID || msg.Headers().Get("Ce-Type") != TypeOrderCreated {
		t.Fatalf("unexpected event: %+v headers=%v", ev, msg.Headers())
	}
}
