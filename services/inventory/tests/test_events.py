import asyncio
import json
from typing import Any

import pytest

from inventory import events
from inventory.domain import InventoryStore
from inventory.events import SUBJECT_REJECTED, SUBJECT_RESERVED, OrderCreatedConsumer, handle


class FakeMsg:
    def __init__(self, payload: Any) -> None:
        self.data = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
        self.result: str | None = None

    async def ack(self) -> None:
        self.result = "ack"

    async def nak(self, delay: float | None = None) -> None:
        self.result = "nak"

    async def term(self) -> None:
        self.result = "term"


class FakePublisher:
    def __init__(self, fail: bool = False) -> None:
        self.sent: list[tuple[str, dict[str, Any], dict[str, str] | None]] = []
        self.fail = fail

    async def publish(
        self, subject: str, payload: bytes, *, headers: dict[str, str] | None = None
    ) -> None:
        if self.fail:
            raise ConnectionError("nats unavailable")
        self.sent.append((subject, json.loads(payload), headers))


def event(order_id: str, *lines: tuple[str, int]) -> dict[str, Any]:
    return {
        "id": order_id,
        "type": "shopflow.order.created.v1",
        "data": {"order_id": order_id, "items": [{"sku": s, "quantity": q} for s, q in lines]},
    }


@pytest.fixture
def store() -> InventoryStore:
    s = InventoryStore()
    s.set_stock("A", 5)
    return s


async def test_reserves_and_acks(store: InventoryStore) -> None:
    msg, pub = FakeMsg(event("o1", ("A", 3))), FakePublisher()
    await handle(msg, store, pub)
    assert msg.result == "ack"
    assert store.get("A").available == 2
    subject, payload, headers = pub.sent[0]
    assert subject == SUBJECT_RESERVED and payload["lines"] == {"A": 3}
    assert headers is not None and headers["Nats-Msg-Id"] == f"{SUBJECT_RESERVED}:o1"


async def test_redelivery_is_idempotent(store: InventoryStore) -> None:
    pub = FakePublisher()
    for _ in range(3):
        await handle(FakeMsg(event("o1", ("A", 3))), store, pub)
    assert store.get("A").available == 2


async def test_rejects_when_out_of_stock(store: InventoryStore) -> None:
    msg, pub = FakeMsg(event("o2", ("A", 9))), FakePublisher()
    await handle(msg, store, pub)
    assert msg.result == "ack"
    assert pub.sent[0][0] == SUBJECT_REJECTED
    assert pub.sent[0][1]["shortages"] == {"A": 4}


async def test_unknown_sku_is_rejected(store: InventoryStore) -> None:
    pub = FakePublisher()
    await handle(FakeMsg(event("o3", ("Z", 1))), store, pub)
    assert pub.sent[0][1]["reason"] == "unknown_sku"


async def test_poison_message_is_terminated(store: InventoryStore) -> None:
    msg = FakeMsg(b"not json")
    await handle(msg, store, FakePublisher())
    assert msg.result == "term"


async def test_publish_failure_is_retried(store: InventoryStore) -> None:
    msg = FakeMsg(event("o4", ("A", 1)))
    await handle(msg, store, FakePublisher(fail=True))
    assert msg.result == "nak"


async def test_consumer_subscribes_again_after_broker_error(
    store: InventoryStore, monkeypatch: pytest.MonkeyPatch
) -> None:
    from nats.js.errors import ServiceUnavailableError

    monkeypatch.setattr(events, "RETRY_DELAY", 0.001)
    msg, processed = FakeMsg(event("o1", ("A", 3))), asyncio.Event()

    class FakeSubscription:
        def __init__(self, results: list[Any]) -> None:
            self.results = results

        async def fetch(self, *_: Any, **__: Any) -> list[FakeMsg]:
            if not self.results:
                processed.set()
                await asyncio.Event().wait()
            result = self.results.pop(0)
            if isinstance(result, Exception):
                raise result
            return [result]

    class FakeConnection:
        def jetstream(self) -> FakePublisher:
            return FakePublisher()

    # The stream loses its leader: the first subscription fails, the next one gets the message.
    subscriptions = [
        FakeSubscription([ServiceUnavailableError()]),
        FakeSubscription([msg]),
    ]
    consumer = OrderCreatedConsumer("nats://unused", store)
    consumer._nc = FakeConnection()

    async def subscribe(_js: Any) -> FakeSubscription:
        return subscriptions.pop(0)

    monkeypatch.setattr(consumer, "_subscribe", subscribe)
    task = asyncio.create_task(consumer._run())
    try:
        await asyncio.wait_for(processed.wait(), timeout=5)
        assert msg.result == "ack"
        assert store.get("A").available == 2
    finally:
        task.cancel()
