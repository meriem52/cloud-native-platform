package events

import (
	"context"

	"github.com/nats-io/nats.go"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/metric"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/trace"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/telemetry"
)

const instrumentation = "github.com/meriem52/cloud-native-platform/services/orders/internal/events"

func tracer() trace.Tracer { return otel.Tracer(instrumentation) }

// sagaOutcomes counts inventory results by subject and disposition.
func sagaOutcomes() metric.Int64Counter {
	c, _ := otel.Meter(instrumentation).Int64Counter("shopflow.orders.inventory_results",
		metric.WithDescription("Inventory results processed by the order saga"), metric.WithUnit("{event}"))
	return c
}

func messagingAttrs(subject, operation string) []attribute.KeyValue {
	return []attribute.KeyValue{
		attribute.String("messaging.system", "nats"),
		attribute.String("messaging.destination.name", subject),
		attribute.String("messaging.operation.type", operation),
	}
}

// startPublish opens a producer span and writes the trace context into the message headers,
// so that consumers continue the same trace across the broker.
func startPublish(ctx context.Context, msg *nats.Msg) (context.Context, trace.Span) {
	ctx, span := tracer().Start(ctx, "publish "+msg.Subject,
		trace.WithSpanKind(trace.SpanKindProducer), trace.WithAttributes(messagingAttrs(msg.Subject, "publish")...))
	otel.GetTextMapPropagator().Inject(ctx, telemetry.HeaderCarrier(msg.Header))
	return ctx, span
}

// startProcess continues the trace carried by a received message.
func startProcess(ctx context.Context, subject string, headers nats.Header) (context.Context, trace.Span) {
	ctx = otel.GetTextMapPropagator().Extract(ctx, telemetry.HeaderCarrier(headers))
	return tracer().Start(ctx, "process "+subject,
		trace.WithSpanKind(trace.SpanKindConsumer), trace.WithAttributes(messagingAttrs(subject, "process")...))
}

func endSpan(span trace.Span, err error) {
	if err != nil {
		span.RecordError(err)
		span.SetStatus(codes.Error, err.Error())
	}
	span.End()
}

// TraceCarrier captures the current trace context (stored with an outbox row).
func TraceCarrier(ctx context.Context) map[string]string {
	c := propagation.MapCarrier{}
	otel.GetTextMapPropagator().Inject(ctx, c)
	return c
}

// ContextFromCarrier restores a trace context captured by TraceCarrier.
func ContextFromCarrier(ctx context.Context, c map[string]string) context.Context {
	return otel.GetTextMapPropagator().Extract(ctx, propagation.MapCarrier(c))
}
