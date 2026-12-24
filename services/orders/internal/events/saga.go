package events

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/nats-io/nats.go/jetstream"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/metric"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

// StatusUpdater applies the outcome of the inventory step to an order.
type StatusUpdater interface {
	UpdateStatus(ctx context.Context, id string, status order.Status) error
}

type inventoryResult struct {
	OrderID string `json:"order_id"`
	Reason  string `json:"reason,omitempty"`
}

// Action tells the consumer what to do with a message.
type Action int

// Message dispositions.
const (
	Ack  Action = iota // processed (or nothing to do)
	Nak                // transient failure, redeliver later
	Term               // poison message, never redeliver
)

// String returns the disposition name (metric attribute).
func (a Action) String() string {
	switch a {
	case Ack:
		return "ack"
	case Nak:
		return "nak"
	default:
		return "term"
	}
}

// HandleInventoryResult maps an inventory result event to an order status change.
func HandleInventoryResult(ctx context.Context, updater StatusUpdater, subject string, data []byte) (Action, error) {
	var status order.Status
	switch subject {
	case SubjectInventoryReserved:
		status = order.StatusConfirmed
	case SubjectInventoryRejected:
		status = order.StatusRejected
	default:
		return Term, fmt.Errorf("unexpected subject %q", subject)
	}
	var res inventoryResult
	if err := json.Unmarshal(data, &res); err != nil || res.OrderID == "" {
		return Term, fmt.Errorf("invalid inventory result: %s", data)
	}
	err := updater.UpdateStatus(ctx, res.OrderID, status)
	switch {
	case err == nil:
		return Ack, nil
	case errors.Is(err, order.ErrNotFound), errors.Is(err, order.ErrInvalidTransition):
		// Nothing sensible to retry: record and move on.
		return Term, err
	default:
		return Nak, err
	}
}

// ConsumeInventoryResults runs the saga step: it updates order statuses from inventory
// results until ctx is cancelled.
func ConsumeInventoryResults(ctx context.Context, js jetstream.JetStream, updater StatusUpdater, logger *slog.Logger) error {
	cons, err := js.CreateOrUpdateConsumer(ctx, StreamName, jetstream.ConsumerConfig{
		Durable:       inventoryResultsDurable,
		FilterSubject: inventoryResultsWildcards,
		AckPolicy:     jetstream.AckExplicitPolicy,
		AckWait:       30 * time.Second,
		MaxDeliver:    10,
	})
	if err != nil {
		return fmt.Errorf("create consumer %s: %w", inventoryResultsDurable, err)
	}
	outcomes := sagaOutcomes()
	cc, err := cons.Consume(func(msg jetstream.Msg) {
		msgCtx, span := startProcess(ctx, msg.Subject(), msg.Headers())
		action, err := HandleInventoryResult(msgCtx, updater, msg.Subject(), msg.Data())
		outcomes.Add(msgCtx, 1, metric.WithAttributes(
			attribute.String("messaging.destination.name", msg.Subject()), attribute.String("disposition", action.String())))
		endSpan(span, err)
		ctx := msgCtx // logs below carry the message trace
		switch action {
		case Ack:
			_ = msg.Ack()
		case Nak:
			logger.WarnContext(ctx, "inventory result will be retried", "subject", msg.Subject(), "error", err)
			_ = msg.NakWithDelay(5 * time.Second)
		case Term:
			logger.ErrorContext(ctx, "inventory result dropped", "subject", msg.Subject(), "error", err)
			_ = msg.Term()
		}
	})
	if err != nil {
		return fmt.Errorf("consume inventory results: %w", err)
	}
	<-ctx.Done()
	cc.Stop()
	return nil
}
