"""Order analytics in DuckDB: an analytical projection of the ORDERS event stream.

The stream is the source of truth. Every event is applied with an idempotent upsert keyed by
order id, so replaying the stream (at start-up, or after a redelivery) converges to the same
state. Queries are plain SQL aggregates, run by DuckDB's columnar engine.
"""

from __future__ import annotations

import threading
from dataclasses import dataclass
from datetime import date, datetime
from typing import Any

import duckdb

SCHEMA = """
CREATE TABLE IF NOT EXISTS orders (
    order_id    VARCHAR PRIMARY KEY,
    customer_id VARCHAR NOT NULL,
    total_cents BIGINT NOT NULL,
    currency    VARCHAR NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL
);
CREATE TABLE IF NOT EXISTS order_lines (
    order_id VARCHAR NOT NULL,
    sku      VARCHAR NOT NULL,
    quantity INTEGER NOT NULL,
    PRIMARY KEY (order_id, sku)
);
CREATE TABLE IF NOT EXISTS order_outcomes (
    order_id   VARCHAR PRIMARY KEY,
    outcome    VARCHAR NOT NULL,
    reason     VARCHAR,
    decided_at TIMESTAMPTZ NOT NULL
);
"""


@dataclass(frozen=True)
class Summary:
    orders: int
    reserved: int
    rejected: int
    pending: int
    revenue_cents: int
    average_order_cents: int
    rejection_rate: float


@dataclass(frozen=True)
class DailyPoint:
    day: date
    orders: int
    revenue_cents: int


@dataclass(frozen=True)
class ProductSales:
    sku: str
    quantity: int
    orders: int


class AnalyticsStore:
    """Thread-safe facade over one DuckDB connection (one cursor per call)."""

    def __init__(
        self,
        database: str = ":memory:",
        *,
        memory_limit: str = "256MB",
        threads: int = 2,
        temp_directory: str | None = None,
    ) -> None:
        config: dict[str, str | bool | int | float | list[str]] = {
            "memory_limit": memory_limit,
            "threads": threads,
        }
        if temp_directory:
            config["temp_directory"] = temp_directory
        self._con = duckdb.connect(database, config=config)
        self._lock = threading.Lock()
        self._con.execute(SCHEMA)

    def close(self) -> None:
        self._con.close()

    def _run(self, sql: str, params: list[Any] | None = None) -> list[tuple[Any, ...]]:
        with self._lock:
            cur = self._con.cursor()
            try:
                return cur.execute(sql, params or []).fetchall()
            finally:
                cur.close()

    # Writes ---------------------------------------------------------------------------------

    def record_order(
        self,
        order_id: str,
        customer_id: str,
        total_cents: int,
        currency: str,
        created_at: datetime,
        lines: dict[str, int],
    ) -> None:
        with self._lock:
            cur = self._con.cursor()
            try:
                cur.execute("BEGIN TRANSACTION")
                cur.execute(
                    "INSERT OR REPLACE INTO orders VALUES (?, ?, ?, ?, ?)",
                    [order_id, customer_id, total_cents, currency, created_at],
                )
                cur.execute("DELETE FROM order_lines WHERE order_id = ?", [order_id])
                if lines:
                    cur.executemany(
                        "INSERT INTO order_lines VALUES (?, ?, ?)",
                        [[order_id, sku, qty] for sku, qty in lines.items()],
                    )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

    def record_outcome(
        self, order_id: str, outcome: str, decided_at: datetime, reason: str | None = None
    ) -> None:
        self._run(
            "INSERT OR REPLACE INTO order_outcomes VALUES (?, ?, ?, ?)",
            [order_id, outcome, reason, decided_at],
        )

    # Queries --------------------------------------------------------------------------------

    def summary(self) -> Summary:
        row = self._run(
            """
            SELECT
                count(*),
                count(*) FILTER (WHERE x.outcome = 'reserved'),
                count(*) FILTER (WHERE x.outcome = 'rejected'),
                count(*) FILTER (WHERE x.outcome IS NULL),
                coalesce(sum(o.total_cents) FILTER (WHERE x.outcome = 'reserved'), 0),
                coalesce(avg(o.total_cents) FILTER (WHERE x.outcome = 'reserved'), 0)
            FROM orders o LEFT JOIN order_outcomes x USING (order_id)
            """
        )[0]
        orders, reserved, rejected, pending, revenue, average = row
        decided = reserved + rejected
        return Summary(
            orders=orders,
            reserved=reserved,
            rejected=rejected,
            pending=pending,
            revenue_cents=int(revenue),
            average_order_cents=round(average),
            rejection_rate=round(rejected / decided, 4) if decided else 0.0,
        )

    def daily(self, days: int) -> list[DailyPoint]:
        rows = self._run(
            """
            WITH calendar AS (
                SELECT CAST(d AS DATE) AS day
                FROM range(current_date - (? - 1)::INTEGER, current_date + 1, INTERVAL 1 DAY) t(d)
            )
            SELECT c.day, count(o.order_id), coalesce(sum(o.total_cents), 0)
            FROM calendar c
            LEFT JOIN orders o ON CAST(timezone('UTC', o.created_at) AS DATE) = c.day
            GROUP BY c.day ORDER BY c.day
            """,
            [days],
        )
        return [DailyPoint(day=r[0], orders=r[1], revenue_cents=int(r[2])) for r in rows]

    def top_products(self, limit: int) -> list[ProductSales]:
        rows = self._run(
            """
            SELECT l.sku, sum(l.quantity) AS quantity, count(DISTINCT l.order_id) AS orders
            FROM order_lines l
            JOIN order_outcomes x ON x.order_id = l.order_id AND x.outcome = 'reserved'
            GROUP BY l.sku ORDER BY quantity DESC, l.sku LIMIT ?
            """,
            [limit],
        )
        return [ProductSales(sku=r[0], quantity=int(r[1]), orders=r[2]) for r in rows]

    def rejection_reasons(self) -> dict[str, int]:
        rows = self._run(
            """
            SELECT coalesce(reason, 'unknown'), count(*) FROM order_outcomes
            WHERE outcome = 'rejected' GROUP BY 1 ORDER BY 2 DESC, 1
            """
        )
        return {r[0]: r[1] for r in rows}
