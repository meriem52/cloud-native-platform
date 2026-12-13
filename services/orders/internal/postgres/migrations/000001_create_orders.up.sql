CREATE TABLE orders (
    id           UUID PRIMARY KEY,
    customer_id  TEXT        NOT NULL,
    currency     CHAR(3)     NOT NULL,
    total_cents  BIGINT      NOT NULL CHECK (total_cents > 0),
    status       TEXT        NOT NULL CHECK (status IN ('PENDING', 'CONFIRMED', 'REJECTED')),
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX orders_customer_created_idx ON orders (customer_id, created_at DESC);

CREATE TABLE order_items (
    order_id          UUID    NOT NULL REFERENCES orders (id) ON DELETE CASCADE,
    line_no           INT     NOT NULL,
    sku               TEXT    NOT NULL,
    quantity          INT     NOT NULL CHECK (quantity BETWEEN 1 AND 1000),
    unit_price_cents  BIGINT  NOT NULL CHECK (unit_price_cents > 0),
    PRIMARY KEY (order_id, line_no),
    UNIQUE (order_id, sku)
);
