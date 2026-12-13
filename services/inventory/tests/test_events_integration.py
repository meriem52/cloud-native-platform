"""End-to-end test against a real NATS JetStream server (set NATS_URL to run)."""

import asyncio
import json
import os

import pytest

from inventory.domain import InventoryStore
from inventory.events import SUBJECT_ORDER_CREATED, SUBJECT_RESERVED, OrderCreatedConsumer

NATS_URL = os.environ.get("NATS_URL")
pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(not NATS_URL, reason="NATS_URL not set"),
]


async def test_consumes_order_created_and_publishes_result() -> None:
    import nats

    assert NATS_URL is not None
    from nats.js.api import StreamConfig
    from nats.js.errors import NotFoundError

    store = InventoryStore()
    store.set_stock("SKU-1", 10)
    consumer = OrderCreatedConsumer(NATS_URL, store)
    await consumer.start()  # starts before the stream exists and must wait for it
    nc = await nats.connect(NATS_URL)
    try:
        js = nc.jetstream()
        # Simulates the producer (orders service), which owns the stream definition.
        try:
            await js.stream_info("ORDERS")
        except NotFoundError:
            await js.add_stream(StreamConfig(name="ORDERS", subjects=["orders.>"]))
        results = await nc.subscribe(SUBJECT_RESERVED)
        order_id = f"it-{os.getpid()}"
        payload = {
            "id": order_id,
            "type": "shopflow.order.created.v1",
            "data": {"order_id": order_id, "items": [{"sku": "SKU-1", "quantity": 4}]},
        }
        await js.publish(SUBJECT_ORDER_CREATED, json.dumps(payload).encode())
        msg = await results.next_msg(timeout=10)
        assert json.loads(msg.data)["order_id"] == order_id
        assert store.get("SKU-1").available == 6
        assert consumer.connected
    finally:
        await nc.drain()
        await consumer.stop()
        await asyncio.sleep(0)
