// Package events publishes domain events to NATS JetStream.
package events

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

// Stream and subjects shared with consumers (see docs/events).
const (
	StreamName                = "ORDERS"
	SubjectOrderCreated       = "orders.created"
	TypeOrderCreated          = "shopflow.order.created.v1"
	SubjectInventoryReserved  = "orders.inventory.reserved"
	SubjectInventoryRejected  = "orders.inventory.rejected"
	inventoryResultsDurable   = "orders-inventory-results"
	inventoryResultsWildcards = "orders.inventory.*"
)

// Envelope is a CloudEvents-inspired wrapper for every event.
type Envelope[T any] struct {
	ID          string    `json:"id"`
	Type        string    `json:"type"`
	Source      string    `json:"source"`
	Time        time.Time `json:"time"`
	SpecVersion string    `json:"specversion"`
	Data        T         `json:"data"`
}

// OrderCreatedLine is a reserved quantity for one SKU.
type OrderCreatedLine struct {
	SKU      string `json:"sku"`
	Quantity int    `json:"quantity"`
}

// OrderCreated is published once an order is persisted.
type OrderCreated struct {
	OrderID    string             `json:"order_id"`
	CustomerID string             `json:"customer_id"`
	TotalCents int64              `json:"total_cents"`
	Currency   string             `json:"currency"`
	Items      []OrderCreatedLine `json:"items"`
}

// NewOrderCreated builds the event envelope for an order.
func NewOrderCreated(o order.Order) Envelope[OrderCreated] {
	lines := make([]OrderCreatedLine, len(o.Items))
	for i, it := range o.Items {
		lines[i] = OrderCreatedLine{SKU: it.SKU, Quantity: it.Quantity}
	}
	return Envelope[OrderCreated]{
		ID:          o.ID,
		Type:        TypeOrderCreated,
		Source:      "orders",
		Time:        o.CreatedAt,
		SpecVersion: "1.0",
		Data: OrderCreated{
			OrderID: o.ID, CustomerID: o.CustomerID, TotalCents: o.TotalCents, Currency: o.Currency, Items: lines,
		},
	}
}

// Publisher publishes order events.
type Publisher interface {
	PublishOrderCreated(ctx context.Context, o order.Order) error
}

// NoopPublisher drops events (used when NATS is not configured).
type NoopPublisher struct{}

// PublishOrderCreated does nothing.
func (NoopPublisher) PublishOrderCreated(context.Context, order.Order) error { return nil }

// JetStreamPublisher publishes to a JetStream stream with server-side de-duplication.
type JetStreamPublisher struct {
	nc *nats.Conn
	js jetstream.JetStream
}

// Connect opens a NATS connection and ensures the ORDERS stream exists with the given number of
// replicas (changing it on an existing stream is applied online by the server).
func Connect(ctx context.Context, url string, replicas int) (*JetStreamPublisher, error) {
	nc, err := nats.Connect(url,
		nats.Name("orders"),
		nats.MaxReconnects(-1),
		nats.ReconnectWait(2*time.Second),
	)
	if err != nil {
		return nil, fmt.Errorf("connect to NATS: %w", err)
	}
	js, err := jetstream.New(nc)
	if err != nil {
		nc.Close()
		return nil, fmt.Errorf("init JetStream: %w", err)
	}
	_, err = js.CreateOrUpdateStream(ctx, jetstream.StreamConfig{
		Name:       StreamName,
		Subjects:   []string{"orders.>"},
		Storage:    jetstream.FileStorage,
		Retention:  jetstream.LimitsPolicy,
		MaxAge:     7 * 24 * time.Hour,
		Duplicates: 2 * time.Minute,
		Replicas:   replicas,
	})
	if err != nil {
		nc.Close()
		return nil, fmt.Errorf("ensure stream %s: %w", StreamName, err)
	}
	return &JetStreamPublisher{nc: nc, js: js}, nil
}

// PublishRaw publishes an encoded event with the given de-duplication ID (outbox relay).
func (p *JetStreamPublisher) PublishRaw(ctx context.Context, subject, msgID string, payload []byte) (err error) {
	msg := nats.NewMsg(subject)
	msg.Data = payload
	msg.Header.Set("Content-Type", "application/json")
	ctx, span := startPublish(ctx, msg)
	defer func() { endSpan(span, err) }()
	if _, err := p.js.PublishMsg(ctx, msg, jetstream.WithMsgID(msgID)); err != nil {
		return fmt.Errorf("publish %s: %w", subject, err)
	}
	return nil
}

// JetStream exposes the JetStream context (used by consumers).
func (p *JetStreamPublisher) JetStream() jetstream.JetStream { return p.js }

// PublishOrderCreated publishes the event and waits for the JetStream ack.
// The order ID is used as Nats-Msg-Id so that retries are de-duplicated by the server.
func (p *JetStreamPublisher) PublishOrderCreated(ctx context.Context, o order.Order) (err error) {
	payload, err := json.Marshal(NewOrderCreated(o))
	if err != nil {
		return fmt.Errorf("encode event: %w", err)
	}
	msg := nats.NewMsg(SubjectOrderCreated)
	msg.Data = payload
	msg.Header.Set("Content-Type", "application/json")
	msg.Header.Set("Ce-Type", TypeOrderCreated)
	ctx, span := startPublish(ctx, msg)
	defer func() { endSpan(span, err) }()
	if _, err := p.js.PublishMsg(ctx, msg, jetstream.WithMsgID(o.ID)); err != nil {
		return fmt.Errorf("publish %s: %w", SubjectOrderCreated, err)
	}
	return nil
}

// Ping reports whether the NATS connection is up.
func (p *JetStreamPublisher) Ping(context.Context) error {
	if !p.nc.IsConnected() {
		return fmt.Errorf("NATS connection status: %s", p.nc.Status())
	}
	return nil
}

// Close drains the connection.
func (p *JetStreamPublisher) Close() { _ = p.nc.Drain() }
