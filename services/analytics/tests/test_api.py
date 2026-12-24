from __future__ import annotations

from datetime import UTC, datetime

from fastapi.testclient import TestClient

from analytics.api import create_app
from analytics.config import Settings
from analytics.store import AnalyticsStore


def client(store: AnalyticsStore | None = None, **settings: object) -> TestClient:
    return TestClient(create_app(Settings(**settings), store))  # type: ignore[arg-type]


def test_probes() -> None:
    with client() as c:
        assert c.get("/healthz").json() == {"status": "ok"}
        assert c.get("/readyz").status_code == 200


def test_endpoints(store: AnalyticsStore) -> None:
    now = datetime.now(UTC)
    store.record_order("o1", "c1", 1500, "EUR", now, {"A": 2})
    store.record_outcome("o1", "reserved", now)
    store.record_order("o2", "c1", 900, "EUR", now, {"B": 1})
    store.record_outcome("o2", "rejected", now, "insufficient_stock")
    c = TestClient(create_app(Settings(), store))
    summary = c.get("/v1/analytics/summary").json()
    assert summary["orders"] == 2
    assert summary["revenue_cents"] == 1500
    assert summary["rejection_rate"] == 0.5
    daily = c.get("/v1/analytics/daily", params={"days": 7}).json()
    assert len(daily) == 7
    assert daily[-1]["orders"] == 2
    assert c.get("/v1/analytics/top-products").json() == [{"sku": "A", "quantity": 2, "orders": 1}]
    assert c.get("/v1/analytics/rejections").json() == {"insufficient_stock": 1}


def test_query_bounds() -> None:
    with client() as c:
        assert c.get("/v1/analytics/daily", params={"days": 0}).status_code == 422
        assert c.get("/v1/analytics/daily", params={"days": 91}).status_code == 422
        assert c.get("/v1/analytics/top-products", params={"limit": 51}).status_code == 422


def test_demo_data() -> None:
    with client(seed_demo_data=True) as c:
        summary = c.get("/v1/analytics/summary").json()
        assert summary["orders"] == 120
        assert 0 < summary["rejection_rate"] < 0.5
        assert len(c.get("/v1/analytics/top-products").json()) == 3
