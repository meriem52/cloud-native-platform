//go:build integration

package events

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"testing"
	"time"

	"github.com/nats-io/nats.go/jetstream"
	"github.com/testcontainers/testcontainers-go"
	tcnats "github.com/testcontainers/testcontainers-go/modules/nats"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

func TestPublishOrderCreatedIsDeduplicated(t *testing.T) {
	ctx := context.Background()
	ctr, err := tcnats.Run(ctx, "nats:2.15.4-alpine")
	if err != nil {
		t.Fatalf("start nats: %v", err)
	}
	t.Cleanup(func() { _ = testcontainers.TerminateContainer(ctr) })
	url, err := ctr.ConnectionString(ctx)
	if err != nil {
		t.Fatal(err)
	}

	pub, err := Connect(ctx, url, 1)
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

func TestSagaConfirmsOrder(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ctr, err := tcnats.Run(ctx, "nats:2.15.4-alpine")
	if err != nil {
		t.Fatalf("start nats: %v", err)
	}
	t.Cleanup(func() { _ = testcontainers.TerminateContainer(ctr) })
	url, _ := ctr.ConnectionString(ctx)
	pub, err := Connect(ctx, url, 1)
	if err != nil {
		t.Fatal(err)
	}
	defer pub.Close()

	repo := order.NewMemoryRepository()
	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1001", Quantity: 1, UnitPriceCents: 8900},
	}}, time.Now())
	_ = repo.Create(ctx, o)

	go func() {
		_ = ConsumeInventoryResults(ctx, pub.JetStream(), repo, slog.New(slog.NewTextHandler(io.Discard, nil)))
	}()
	if err := pub.PublishRaw(ctx, SubjectInventoryReserved, "reserved:"+o.ID, []byte(`{"order_id":"`+o.ID+`"}`)); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		if got, _ := repo.Get(ctx, o.ID); got.Status == order.StatusConfirmed {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("order was not confirmed by the saga")
}
