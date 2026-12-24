from __future__ import annotations

from datetime import UTC, datetime, timedelta

from analytics.store import AnalyticsStore

NOW = datetime.now(UTC)


def test_empty_store(store: AnalyticsStore) -> None:
    s = store.summary()
    assert (s.orders, s.revenue_cents, s.rejection_rate) == (0, 0, 0.0)
    assert store.top_products(5) == []
    assert store.rejection_reasons() == {}


def test_summary_counts_revenue_of_reserved_orders_only(store: AnalyticsStore) -> None:
    store.record_order("o1", "c1", 1000, "EUR", NOW, {"A": 1})
    store.record_order("o2", "c1", 3000, "EUR", NOW, {"A": 2, "B": 1})
    store.record_order("o3", "c2", 500, "EUR", NOW, {"B": 1})
    store.record_order("o4", "c3", 700, "EUR", NOW, {"C": 1})
    store.record_outcome("o1", "reserved", NOW)
    store.record_outcome("o2", "reserved", NOW)
    store.record_outcome("o3", "rejected", NOW, "insufficient_stock")

    s = store.summary()
    assert (s.orders, s.reserved, s.rejected, s.pending) == (4, 2, 1, 1)
    assert s.revenue_cents == 4000
    assert s.average_order_cents == 2000
    assert s.rejection_rate == round(1 / 3, 4)
    assert store.rejection_reasons() == {"insufficient_stock": 1}


def test_replay_is_idempotent(store: AnalyticsStore) -> None:
    for _ in range(3):
        store.record_order("o1", "c1", 1000, "EUR", NOW, {"A": 2})
        store.record_outcome("o1", "reserved", NOW)
    s = store.summary()
    assert (s.orders, s.reserved, s.revenue_cents) == (1, 1, 1000)
    assert [(p.sku, p.quantity) for p in store.top_products(5)] == [("A", 2)]


def test_outcome_before_order_is_kept(store: AnalyticsStore) -> None:
    store.record_outcome("o1", "reserved", NOW)
    assert store.summary().orders == 0
    store.record_order("o1", "c1", 900, "EUR", NOW, {"A": 1})
    assert store.summary().reserved == 1


def test_top_products_ranks_reserved_quantities(store: AnalyticsStore) -> None:
    store.record_order("o1", "c1", 1, "EUR", NOW, {"A": 1, "B": 5})
    store.record_order("o2", "c1", 1, "EUR", NOW, {"A": 3})
    store.record_order("o3", "c1", 1, "EUR", NOW, {"C": 50})
    store.record_outcome("o1", "reserved", NOW)
    store.record_outcome("o2", "reserved", NOW)
    store.record_outcome("o3", "rejected", NOW, "insufficient_stock")
    top = store.top_products(2)
    assert [(p.sku, p.quantity, p.orders) for p in top] == [("B", 5, 1), ("A", 4, 2)]


def test_daily_fills_days_without_orders(store: AnalyticsStore) -> None:
    store.record_order("o1", "c1", 1000, "EUR", NOW, {"A": 1})
    store.record_order("o2", "c1", 2000, "EUR", NOW - timedelta(days=2), {"A": 1})
    store.record_order("old", "c1", 9999, "EUR", NOW - timedelta(days=30), {"A": 1})
    points = store.daily(3)
    assert len(points) == 3
    assert [p.orders for p in points] == [1, 0, 1]
    assert points[-1].revenue_cents == 1000


def test_file_database_survives_reopen(tmp_path: object) -> None:
    path = f"{tmp_path}/analytics.duckdb"
    s = AnalyticsStore(path)
    s.record_order("o1", "c1", 1000, "EUR", NOW, {"A": 1})
    s.close()
    s = AnalyticsStore(path)
    assert s.summary().orders == 1
    s.close()
