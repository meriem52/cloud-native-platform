import json
import logging
from typing import Any

import pytest
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from inventory import telemetry
from inventory.domain import InventoryStore
from inventory.events import SUBJECT_ORDER_CREATED, SUBJECT_RESERVED, handle

TRACE_ID = "4bf92f3577b34da6a3ce929d0e0e4736"
TRACEPARENT = f"00-{TRACE_ID}-00f067aa0ba902b7-01"

_exporter = InMemorySpanExporter()
_provider = TracerProvider()
_provider.add_span_processor(SimpleSpanProcessor(_exporter))
trace.set_tracer_provider(_provider)


@pytest.fixture(autouse=True)
def _reset() -> None:
    _exporter.clear()


class Msg:
    subject = SUBJECT_ORDER_CREATED

    def __init__(self, payload: dict[str, Any], headers: dict[str, str] | None) -> None:
        self.data = json.dumps(payload).encode()
        self.headers = headers
        self.result = ""

    async def ack(self) -> None:
        self.result = "ack"

    async def nak(self, delay: float | None = None) -> None:
        self.result = "nak"

    async def term(self) -> None:
        self.result = "term"


class Publisher:
    def __init__(self) -> None:
        self.headers: dict[str, str] = {}

    async def publish(
        self, subject: str, payload: bytes, *, headers: dict[str, str] | None = None
    ) -> None:
        self.headers = headers or {}


def order_created() -> dict[str, Any]:
    return {
        "id": "e1",
        "type": "shopflow.order.created.v1",
        "source": "orders",
        "time": "2026-01-01T00:00:00Z",
        "specversion": "1.0",
        "data": {
            "order_id": "o-1",
            "customer_id": "c",
            "total_cents": 1,
            "currency": "EUR",
            "items": [{"sku": "SKU-1", "quantity": 1}],
        },
    }


async def test_consumer_span_continues_the_producer_trace_and_propagates_it() -> None:
    store = InventoryStore()
    store.set_stock("SKU-1", 5)
    msg, pub = Msg(order_created(), {"traceparent": TRACEPARENT}), Publisher()

    await handle(msg, store, pub)

    assert msg.result == "ack"
    [span] = _exporter.get_finished_spans()
    assert span.name == f"process {SUBJECT_ORDER_CREATED}"
    assert span.kind == trace.SpanKind.CONSUMER
    assert format(span.context.trace_id, "032x") == TRACE_ID
    # The result event carries the same trace, plus the de-duplication id.
    assert pub.headers["traceparent"].split("-")[1] == TRACE_ID
    assert pub.headers["Nats-Msg-Id"] == f"{SUBJECT_RESERVED}:o-1"


async def test_message_without_trace_starts_a_new_trace() -> None:
    store = InventoryStore()
    store.set_stock("SKU-1", 5)
    await handle(Msg(order_created(), None), store, Publisher())
    [span] = _exporter.get_finished_spans()
    assert format(span.context.trace_id, "032x") != TRACE_ID


async def test_invalid_event_marks_the_span_as_error() -> None:
    msg = Msg({"nope": True}, {"traceparent": TRACEPARENT})
    await handle(msg, InventoryStore(), Publisher())
    assert msg.result == "term"
    [span] = _exporter.get_finished_spans()
    assert span.status.status_code == trace.StatusCode.ERROR


def test_log_filter_adds_trace_ids() -> None:
    record = logging.LogRecord("t", logging.INFO, __file__, 1, "m", None, None)
    with trace.get_tracer("t").start_as_current_span("op") as span:
        telemetry.TraceContextFilter().filter(record)
        assert record.__dict__["trace_id"] == format(span.get_span_context().trace_id, "032x")
    outside = logging.LogRecord("t", logging.INFO, __file__, 1, "m", None, None)
    telemetry.TraceContextFilter().filter(outside)
    assert outside.__dict__["trace_id"] == ""


def test_enabled_requires_endpoint(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("OTEL_EXPORTER_OTLP_ENDPOINT", raising=False)
    monkeypatch.delenv("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT", raising=False)
    assert not telemetry.enabled()
    monkeypatch.setenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://collector:4318")
    assert telemetry.enabled()
    monkeypatch.setenv("OTEL_SDK_DISABLED", "true")
    assert not telemetry.enabled()


def test_setup_with_endpoint_instruments_the_app(monkeypatch: pytest.MonkeyPatch) -> None:
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    monkeypatch.setenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://127.0.0.1:1")
    monkeypatch.delenv("OTEL_SDK_DISABLED", raising=False)
    app = FastAPI()

    @app.get("/v1/ping")
    async def ping() -> dict[str, str]:
        return {"status": "ok"}

    telemetry.setup(app, version="test")
    _exporter.clear()
    TestClient(app).get("/v1/ping", headers={"traceparent": TRACEPARENT})
    server = [s for s in _exporter.get_finished_spans() if s.kind == trace.SpanKind.SERVER]
    assert server, "the FastAPI app must produce a server span"
    assert format(server[0].context.trace_id, "032x") == TRACE_ID
