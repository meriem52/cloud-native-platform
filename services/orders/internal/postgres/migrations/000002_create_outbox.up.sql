-- Transactional outbox: events are written in the same transaction as the business change
-- and relayed asynchronously to NATS JetStream.
CREATE TABLE outbox (
    id            BIGSERIAL   PRIMARY KEY,
    aggregate_id  UUID        NOT NULL,
    subject       TEXT        NOT NULL,
    msg_id        TEXT        NOT NULL UNIQUE,
    payload       JSONB       NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    published_at  TIMESTAMPTZ,
    attempts      INT         NOT NULL DEFAULT 0
);

CREATE INDEX outbox_unpublished_idx ON outbox (id) WHERE published_at IS NULL;
