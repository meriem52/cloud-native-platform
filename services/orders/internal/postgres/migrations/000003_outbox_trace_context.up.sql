-- W3C trace context of the request that produced the event (traceparent, tracestate), so that
-- the asynchronous relay publishes the event in the same distributed trace.
ALTER TABLE outbox ADD COLUMN trace_context JSONB NOT NULL DEFAULT '{}'::jsonb;
