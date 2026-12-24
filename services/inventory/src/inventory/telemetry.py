"""OpenTelemetry: traces and metrics over OTLP, and trace ids in every log line.

Configured with the standard OTEL_* environment variables. Without an OTLP endpoint nothing is
exported, but the W3C trace context is still read from and written to NATS headers, so a trace
crossing this service is never broken.
"""

from __future__ import annotations

import logging
import os
from collections.abc import Iterator, Mapping, MutableMapping
from contextlib import contextmanager

from fastapi import FastAPI
from opentelemetry import metrics, propagate, trace
from opentelemetry.context import Context
from opentelemetry.trace import SpanKind, Status, StatusCode

SERVICE = "inventory"
_tracer = trace.get_tracer("inventory.events")
_meter = metrics.get_meter("inventory.events")
reservations = _meter.create_counter(
    "shopflow.inventory.reservations",
    unit="{event}",
    description="Order reservations decided by the inventory service, by outcome",
)


def enabled() -> bool:
    endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT") or os.getenv(
        "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"
    )
    return bool(endpoint) and os.getenv("OTEL_SDK_DISABLED", "").lower() != "true"


def setup(app: FastAPI, version: str) -> None:
    """Install providers (when enabled) and instrument the FastAPI app."""
    if enabled():
        from opentelemetry.exporter.otlp.proto.http.metric_exporter import OTLPMetricExporter
        from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
        from opentelemetry.sdk.metrics import MeterProvider
        from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        resource = Resource.create(
            {"service.name": SERVICE, "service.version": version, "service.namespace": "shopflow"}
        )
        tp = TracerProvider(resource=resource)
        tp.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
        trace.set_tracer_provider(tp)
        reader = PeriodicExportingMetricReader(OTLPMetricExporter())
        metrics.set_meter_provider(MeterProvider(resource=resource, metric_readers=[reader]))

    from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor

    # Probes are excluded: they would drown real traffic. Server spans also produce the
    # http.server.request.duration histogram (RED metrics).
    FastAPIInstrumentor.instrument_app(app, excluded_urls="healthz,readyz")


class TraceContextFilter(logging.Filter):
    """Adds trace_id and span_id (empty outside a span) to every log record."""

    def filter(self, record: logging.LogRecord) -> bool:
        ctx = trace.get_current_span().get_span_context()
        record.trace_id = format(ctx.trace_id, "032x") if ctx.is_valid else ""
        record.span_id = format(ctx.span_id, "016x") if ctx.is_valid else ""
        return True


def extract(headers: Mapping[str, str] | None) -> Context:
    return propagate.extract(dict(headers or {}))


def inject(headers: MutableMapping[str, str]) -> MutableMapping[str, str]:
    propagate.inject(headers)
    return headers


@contextmanager
def process_span(subject: str, headers: Mapping[str, str] | None) -> Iterator[trace.Span]:
    """Consumer span continuing the trace carried by a NATS message."""
    with _tracer.start_as_current_span(
        f"process {subject}",
        context=extract(headers),
        kind=SpanKind.CONSUMER,
        attributes={
            "messaging.system": "nats",
            "messaging.destination.name": subject,
            "messaging.operation.type": "process",
        },
        record_exception=True,
        set_status_on_exception=True,
    ) as span:
        yield span


def mark_error(span: trace.Span, message: str) -> None:
    span.set_status(Status(StatusCode.ERROR, message))
