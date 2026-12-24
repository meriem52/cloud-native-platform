from __future__ import annotations

import json
from dataclasses import dataclass, field
from datetime import UTC, datetime

from analytics import events
from analytics.store import AnalyticsStore


def created(order_id: str = "o1", total: int = 2500) -> bytes:
    return json.dumps(
        {
            "id": order_id,
            "type": "shopflow.order.created.v1",
            "source": "orders",
            "time": "2026-12-24T10:00:00Z",
            "specversion": "1.0",
            "data": {
                "order_id": order_id,
                "customer_id": "c1",
                "total_cents": total,
                "currency": "EUR",
                "items": [{"sku": "A", "quantity": 1}, {"sku": "A", "quantity": 2}],
            },
        }
    ).encode()


@dataclass
class Msg:
    subject: str
    data: bytes
    headers: dict[str, str] = field(default_factory=dict)


def test_order_created_merges_duplicate_lines(store: AnalyticsStore) -> None:
    assert events.apply(store, events.SUBJECT_ORDER_CREATED, created())
    assert store.summary().orders == 1
    store.record_outcome("o1", "reserved", now())
    assert [(p.sku, p.quantity) for p in store.top_products(1)] == [("A", 3)]


def now() -> datetime:
    return datetime.now(UTC)


def test_inventory_results(store: AnalyticsStore) -> None:
    events.apply(store, events.SUBJECT_ORDER_CREATED, created("o1"))
    events.apply(store, events.SUBJECT_ORDER_CREATED, created("o2"))
    events.apply(store, events.SUBJECT_RESERVED, b'{"order_id":"o1","time":"2026-12-24T10:00:01Z"}')
    events.apply(
        store,
        events.SUBJECT_REJECTED,
        b'{"order_id":"o2","time":"2026-12-24T10:00:01Z","reason":"unknown_sku","sku":"Z"}',
    )
    s = store.summary()
    assert (s.reserved, s.rejected, s.revenue_cents) == (1, 1, 2500)
    assert store.rejection_reasons() == {"unknown_sku": 1}


def test_unknown_subject_is_ignored(store: AnalyticsStore) -> None:
    assert events.apply(store, "orders.shipped", b"{}")
    assert store.summary().orders == 0


def test_invalid_event_is_skipped(store: AnalyticsStore) -> None:
    assert not events.apply(store, events.SUBJECT_ORDER_CREATED, b'{"id":"x"}')
    assert not events.apply(store, events.SUBJECT_RESERVED, b"not json")
    assert store.summary().orders == 0


async def test_handle_applies_message(store: AnalyticsStore) -> None:
    await events.handle(Msg(events.SUBJECT_ORDER_CREATED, created()), store)
    await events.handle(Msg(events.SUBJECT_ORDER_CREATED, b"{}"), store)
    assert store.summary().orders == 1
