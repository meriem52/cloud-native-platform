//go:build integration

package postgres

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"testing"
	"time"

	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/propagation"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/trace"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

type fakePublisher struct {
	fail bool
	sent []string
}

func (f *fakePublisher) PublishRaw(_ context.Context, subject, msgID string, payload []byte) error {
	if f.fail {
		return errors.New("broker down")
	}
	var ev events.Envelope[events.OrderCreated]
	if err := json.Unmarshal(payload, &ev); err != nil || ev.Data.OrderID != msgID {
		return errors.New("unexpected payload")
	}
	f.sent = append(f.sent, subject+"/"+msgID)
	return nil
}

func TestOutboxIsWrittenAndRelayed(t *testing.T) {
	ctx := context.Background()
	pool := startPostgres(t)
	repo := New(pool)
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))

	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1", Quantity: 1, UnitPriceCents: 100},
	}}, time.Now())
	if err := repo.Create(ctx, o); err != nil {
		t.Fatal(err)
	}

	// Broker down: nothing is lost, the event stays pending.
	down := &fakePublisher{fail: true}
	if n, err := NewRelay(pool, down, logger).RunOnce(ctx); err != nil || n != 0 {
		t.Fatalf("relay with broker down: n=%d err=%v", n, err)
	}
	relay := NewRelay(pool, &fakePublisher{}, logger)
	if pending, _ := relay.Pending(ctx); pending != 1 {
		t.Fatalf("pending = %d, want 1", pending)
	}

	// Broker back: the event is published exactly once.
	pub := &fakePublisher{}
	relay = NewRelay(pool, pub, logger)
	for range 2 {
		if _, err := relay.RunOnce(ctx); err != nil {
			t.Fatal(err)
		}
	}
	if len(pub.sent) != 1 || pub.sent[0] != events.SubjectOrderCreated+"/"+o.ID {
		t.Fatalf("sent = %v", pub.sent)
	}
	if pending, _ := relay.Pending(ctx); pending != 0 {
		t.Fatalf("pending = %d, want 0", pending)
	}
	var attempts int
	_ = pool.QueryRow(ctx, `SELECT attempts FROM outbox WHERE msg_id = $1`, o.ID).Scan(&attempts)
	if attempts != 2 {
		t.Fatalf("attempts = %d, want 2 (one failure, one success)", attempts)
	}
}

func TestUpdateStatus(t *testing.T) {
	ctx := context.Background()
	repo := New(startPostgres(t))
	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1", Quantity: 1, UnitPriceCents: 100},
	}}, time.Now())
	if err := repo.Create(ctx, o); err != nil {
		t.Fatal(err)
	}
	if err := repo.UpdateStatus(ctx, o.ID, order.StatusRejected); err != nil {
		t.Fatalf("pending -> rejected: %v", err)
	}
	if err := repo.UpdateStatus(ctx, o.ID, order.StatusConfirmed); !errors.Is(err, order.ErrInvalidTransition) {
		t.Fatalf("rejected -> confirmed must fail, got %v", err)
	}
	if err := repo.UpdateStatus(ctx, order.NewID(), order.StatusConfirmed); !errors.Is(err, order.ErrNotFound) {
		t.Fatalf("expected ErrNotFound, got %v", err)
	}
	got, _ := repo.Get(ctx, o.ID)
	if got.Status != order.StatusRejected {
		t.Fatalf("status = %s", got.Status)
	}
}

type tracePublisher struct{ traceIDs []string }

func (p *tracePublisher) PublishRaw(ctx context.Context, _, _ string, _ []byte) error {
	p.traceIDs = append(p.traceIDs, trace.SpanContextFromContext(ctx).TraceID().String())
	return nil
}

func TestOutboxRelayContinuesTheRequestTrace(t *testing.T) {
	otel.SetTextMapPropagator(propagation.TraceContext{})
	tp := sdktrace.NewTracerProvider()
	pool := startPostgres(t)
	repo := New(pool)

	reqCtx, span := tp.Tracer("test").Start(context.Background(), "POST /v1/orders")
	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1", Quantity: 1, UnitPriceCents: 100},
	}}, time.Now())
	if err := repo.Create(reqCtx, o); err != nil {
		t.Fatal(err)
	}
	span.End()

	// The relay runs later, in a background context without any span.
	pub := &tracePublisher{}
	if _, err := NewRelay(pool, pub, slog.New(slog.NewTextHandler(io.Discard, nil))).RunOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	if want := span.SpanContext().TraceID().String(); len(pub.traceIDs) != 1 || pub.traceIDs[0] != want {
		t.Fatalf("relayed trace ids = %v, want [%s]", pub.traceIDs, want)
	}
}
