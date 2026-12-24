"""Deterministic demo orders, for a local run without the event stream."""

from __future__ import annotations

import random
from datetime import UTC, datetime, timedelta

from analytics.store import AnalyticsStore

# Same SKUs and prices as the catalog demo data.
PRICES = {"SKU-1001": 8900, "SKU-1002": 32900, "SKU-1003": 12900}


def seed(store: AnalyticsStore, *, orders: int = 120, days: int = 14) -> None:
    rng = random.Random(42)  # noqa: S311 - demo data, not security sensitive
    now = datetime.now(UTC)
    for n in range(orders):
        skus = rng.sample(sorted(PRICES), k=rng.randint(1, 2))
        lines = {sku: rng.randint(1, 4) for sku in skus}
        total = sum(PRICES[sku] * qty for sku, qty in lines.items())
        created = now - timedelta(days=rng.randrange(days), minutes=rng.randrange(1440))
        order_id = f"demo-{n:04d}"
        store.record_order(order_id, f"customer-{n % 17}", total, "EUR", created, lines)
        draw = rng.random()
        if draw < 0.85:
            store.record_outcome(order_id, "reserved", created + timedelta(seconds=1))
        elif draw < 0.95:
            store.record_outcome(
                order_id, "rejected", created + timedelta(seconds=1), "insufficient_stock"
            )
