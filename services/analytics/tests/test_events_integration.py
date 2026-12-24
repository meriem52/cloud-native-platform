"""End-to-end test against a real NATS JetStream server (set NATS_URL to run)."""

from __future__ import annotations

import asyncio
import json
import os
from collections.abc import Callable

import pytest

from analytics.events import SUBJECT_ORDER_CREATED, SUBJECT_RESERVED, OrdersProjection
from analytics.store import AnalyticsStore

NATS_URL = os.environ.get("NATS_URL")
pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(not NATS_URL, reason="NATS_URL not set"),
]


def created(order_id: str, total: int) -> bytes:
    return json.dumps(
        {
            "id": order_id,
            "type": "shopflow.order.created.v1",
            "time": "2026-12-24T10:00:00Z",
            "data": {
                "order_id": order_id,
                "customer_id": "c1",
                "total_cents": total,
                "currency": "EUR",
                "items": [{"sku": "SKU-1", "quantity": 1}],
            },
        }
    ).encode()


async def wait_for(predicate: Callable[[], bool], seconds: float = 10) -> None:
    deadline = asyncio.get_running_loop().time() + seconds
    while not predicate():
        assert asyncio.get_running_loop().time() < deadline, "timed out"
        await asyncio.sleep(0.1)


async def test_replays_history_then_follows_new_events() -> None:
    import nats
    from nats.js.api import StreamConfig

    assert NATS_URL is not None
    nc = await nats.connect(NATS_URL)
    js = nc.jetstream()
    stream = f"ORDERS_IT_{os.getpid()}"
    try:
        # A private stream with the production subjects would clash with other tests: the
        # projection is pointed at it through the module constant.
        await js.add_stream(StreamConfig(name=stream, subjects=[f"it{os.getpid()}.orders.>"]))
        prefix = f"it{os.getpid()}."
        await js.publish(prefix + SUBJECT_ORDER_CREATED, created("o1", 1000))
        await js.publish(prefix + SUBJECT_RESERVED, b'{"order_id":"o1"}')

        store = AnalyticsStore()
        projection = OrdersProjection(NATS_URL, store, stream=stream, prefix=prefix)
        await projection.start()
        try:
            await wait_for(lambda: projection.caught_up)
            assert store.summary().revenue_cents == 1000  # history replayed

            await js.publish(prefix + SUBJECT_ORDER_CREATED, created("o2", 500))
            await js.publish(prefix + SUBJECT_RESERVED, b'{"order_id":"o2"}')
            await wait_for(lambda: store.summary().reserved == 2)
            assert store.summary().revenue_cents == 1500
            assert projection.connected
        finally:
            await projection.stop()
            store.close()
    finally:
        await js.delete_stream(stream)
        await nc.drain()


async def test_ready_before_the_stream_exists() -> None:
    """No ORDERS stream yet (orders has not started): no event to replay, so ready."""
    from httpx import ASGITransport, AsyncClient

    from analytics.api import create_app
    from analytics.config import Settings

    assert NATS_URL is not None
    app = create_app(Settings(nats_url=NATS_URL, stream_name=f"MISSING_{os.getpid()}"))
    async with (
        app.router.lifespan_context(app),
        AsyncClient(transport=ASGITransport(app=app), base_url="http://t") as client,
    ):
        for _ in range(100):
            if (await client.get("/readyz")).status_code == 200:
                break
            await asyncio.sleep(0.1)
        assert (await client.get("/readyz")).json() == {"status": "ready"}
