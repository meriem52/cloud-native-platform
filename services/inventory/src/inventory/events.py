"""NATS JetStream consumer: reserves stock when an order is created.

Delivery is at-least-once, so handling must be idempotent: reservations are keyed by
order id in the store, and a redelivered OrderCreated event is a no-op.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import logging
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any, Protocol

from pydantic import BaseModel, Field, ValidationError

from inventory import telemetry
from inventory.domain import InsufficientStockError, InventoryStore, UnknownSkuError

log = logging.getLogger("inventory.events")

STREAM = "ORDERS"
SUBJECT_ORDER_CREATED = "orders.created"
SUBJECT_RESERVED = "orders.inventory.reserved"
SUBJECT_REJECTED = "orders.inventory.rejected"
DURABLE = "inventory-order-created"
RETRY_DELAY = 0.5  # seconds, doubled after each failed subscription


class OrderLine(BaseModel):
    sku: str = Field(min_length=1)
    quantity: int = Field(ge=1)


class OrderCreatedData(BaseModel):
    order_id: str = Field(min_length=1)
    items: list[OrderLine] = Field(min_length=1)


class OrderCreated(BaseModel):
    id: str
    type: str
    data: OrderCreatedData


class Message(Protocol):
    """Subset of nats.aio.msg.Msg used by the handler (eases testing)."""

    data: bytes

    async def ack(self) -> None: ...
    async def nak(self, delay: float | None = None) -> None: ...
    async def term(self) -> None: ...


class Publisher(Protocol):
    async def publish(
        self, subject: str, payload: bytes, *, headers: dict[str, str] | None = None
    ) -> Any: ...


@dataclass
class Outcome:
    subject: str
    payload: dict[str, Any]


def decide(store: InventoryStore, event: OrderCreated) -> Outcome:
    """Apply the reservation and return the result event to publish."""
    order_id = event.data.order_id
    lines: dict[str, int] = {}
    for line in event.data.items:
        lines[line.sku] = lines.get(line.sku, 0) + line.quantity
    base = {"order_id": order_id, "time": datetime.now(UTC).isoformat()}
    try:
        store.reserve(order_id, lines)
    except InsufficientStockError as exc:
        return Outcome(
            SUBJECT_REJECTED, base | {"reason": "insufficient_stock", "shortages": exc.shortages}
        )
    except UnknownSkuError as exc:
        return Outcome(SUBJECT_REJECTED, base | {"reason": "unknown_sku", "sku": exc.sku})
    return Outcome(SUBJECT_RESERVED, base | {"lines": lines})


async def handle(msg: Message, store: InventoryStore, publisher: Publisher) -> None:
    subject = getattr(msg, "subject", SUBJECT_ORDER_CREATED)
    with telemetry.process_span(subject, getattr(msg, "headers", None)) as span:
        try:
            event = OrderCreated.model_validate_json(msg.data)
        except ValidationError as exc:
            # Poison message: retrying cannot succeed, stop redelivery.
            log.error("invalid OrderCreated event, terminating", extra={"error": str(exc)})
            telemetry.mark_error(span, "invalid event")
            await msg.term()
            return
        try:
            outcome = decide(store, event)
            # The result event continues the same trace (traceparent in the NATS headers).
            headers = telemetry.inject({"Nats-Msg-Id": f"{outcome.subject}:{event.data.order_id}"})
            await publisher.publish(
                outcome.subject, json.dumps(outcome.payload).encode(), headers=dict(headers)
            )
        except Exception:
            log.exception("failed to process order %s, will retry", event.data.order_id)
            telemetry.mark_error(span, "processing failed")
            await msg.nak(delay=5)
            return
        telemetry.reservations.add(1, {"outcome": outcome.subject.rsplit(".", 1)[-1]})
        log.info("processed order %s -> %s", event.data.order_id, outcome.subject)
        await msg.ack()


class OrderCreatedConsumer:
    """Durable pull consumer running as a background task of the API process."""

    def __init__(self, url: str, store: InventoryStore, batch: int = 10) -> None:
        self._url = url
        self._store = store
        self._batch = batch
        self._task: asyncio.Task[None] | None = None
        self._nc: Any = None

    @property
    def connected(self) -> bool:
        return bool(self._nc is not None and self._nc.is_connected)

    async def start(self) -> None:
        import nats

        self._nc = await nats.connect(self._url, name="inventory", max_reconnect_attempts=-1)
        self._task = asyncio.create_task(self._run(), name="order-created-consumer")

    async def _subscribe(self, js: Any) -> Any:
        """Bind the durable consumer once the stream exists.

        The ORDERS stream is owned by its producer (the orders service): the consumer never
        declares it, so the two services cannot fight over its configuration.
        """
        from nats.js.api import AckPolicy, ConsumerConfig
        from nats.js.errors import NotFoundError

        delay = 0.5
        while True:
            try:
                await js.stream_info(STREAM)
                break
            except NotFoundError:
                log.warning("stream %s not found yet, retrying in %.1fs", STREAM, delay)
                await asyncio.sleep(delay)
                delay = min(delay * 2, 10)
        return await js.pull_subscribe(
            SUBJECT_ORDER_CREATED,
            durable=DURABLE,
            stream=STREAM,
            config=ConsumerConfig(ack_policy=AckPolicy.EXPLICIT, max_deliver=10, ack_wait=30),
        )

    async def _run(self) -> None:
        """Consume until cancelled, subscribing again after any broker error.

        Losing a server makes fetches fail (no responders, leadership change) while the
        cluster elects new leaders: the task must outlive this, or reservations would stop
        silently behind a healthy API.
        """
        from nats.errors import Error as NatsError

        delay = RETRY_DELAY
        while True:
            try:
                js = self._nc.jetstream()
                sub = await self._subscribe(js)
                delay = RETRY_DELAY
                await self._consume(js, sub)
            except (NatsError, TimeoutError) as exc:
                log.warning("consumer interrupted, subscribing again in %.1fs: %r", delay, exc)
                await asyncio.sleep(delay)
                delay = min(delay * 2, 10)

    async def _consume(self, js: Any, sub: Any) -> None:
        import nats.errors

        log.info("consuming %s with durable consumer %s", SUBJECT_ORDER_CREATED, DURABLE)
        while True:
            try:
                msgs = await sub.fetch(self._batch, timeout=2)
            except nats.errors.TimeoutError:
                continue
            for msg in msgs:
                await handle(msg, self._store, js)

    async def stop(self) -> None:
        if self._task is not None:
            self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._task
        if self._nc is not None:
            await self._nc.drain()
