import logging

import pytest
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from analytics import telemetry
from analytics.events import SUBJECT_RESERVED, handle
from analytics.store import AnalyticsStore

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
    def __init__(self, subject: str, data: bytes, headers: dict[str, str] | None) -> None:
        self.subject = subject
        self.data = data
        self.headers = headers


async def test_consumer_span_continues_the_producer_trace(store: AnalyticsStore) -> None:
    await handle(Msg(SUBJECT_RESERVED, b'{"order_id":"o1"}', {"traceparent": TRACEPARENT}), store)
    [span] = _exporter.get_finished_spans()
    assert span.name == f"process {SUBJECT_RESERVED}"
    assert span.kind == trace.SpanKind.CONSUMER
    assert format(span.context.trace_id, "032x") == TRACE_ID


async def test_invalid_event_marks_the_span_as_error(store: AnalyticsStore) -> None:
    await handle(Msg(SUBJECT_RESERVED, b"{}", None), store)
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
