"""Projection of the ORDERS stream into the analytics store.

The service owns no durable consumer: at start-up an ordered consumer replays the stream from
its first message (the stream keeps 7 days of events) and then follows new ones. The DuckDB
projection is therefore disposable, rebuilt by every replica, and never drifts from the
stream. Handlers are idempotent upserts, so a replay or a redelivery changes nothing.
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
from datetime import UTC, datetime
from typing import Any, Protocol

from pydantic import BaseModel, Field, ValidationError

from analytics import telemetry
from analytics.store import AnalyticsStore

log = logging.getLogger("analytics.events")

STREAM = "ORDERS"
SUBJECTS = "orders.>"
SUBJECT_ORDER_CREATED = "orders.created"
SUBJECT_RESERVED = "orders.inventory.reserved"
SUBJECT_REJECTED = "orders.inventory.rejected"


class OrderLine(BaseModel):
    sku: str = Field(min_length=1)
    quantity: int = Field(ge=1)


class OrderCreatedData(BaseModel):
    order_id: str = Field(min_length=1)
    customer_id: str = ""
    total_cents: int = Field(ge=0)
    currency: str = "EUR"
    items: list[OrderLine] = Field(min_length=1)


class OrderCreated(BaseModel):
    id: str
    type: str
    time: datetime
    data: OrderCreatedData


class InventoryResult(BaseModel):
    order_id: str = Field(min_length=1)
    time: datetime | None = None
    reason: str | None = None


class Message(Protocol):
    subject: str
    data: bytes


def apply(store: AnalyticsStore, subject: str, data: bytes) -> bool:
    """Apply one event to the projection. Returns False for an event it cannot read."""
    try:
        if subject == SUBJECT_ORDER_CREATED:
            event = OrderCreated.model_validate_json(data)
            lines: dict[str, int] = {}
            for line in event.data.items:
                lines[line.sku] = lines.get(line.sku, 0) + line.quantity
            store.record_order(
                event.data.order_id,
                event.data.customer_id,
                event.data.total_cents,
                event.data.currency,
                event.time,
                lines,
            )
        elif subject in (SUBJECT_RESERVED, SUBJECT_REJECTED):
            result = InventoryResult.model_validate_json(data)
            store.record_outcome(
                result.order_id,
                subject.rsplit(".", 1)[-1],
                result.time or datetime.now(UTC),
                result.reason,
            )
        else:
            return True  # another event type of the stream: not part of the projection
    except ValidationError as exc:
        log.error("unreadable %s event skipped", subject, extra={"error": str(exc)})
        return False
    return True


async def handle(msg: Message, store: AnalyticsStore, prefix: str = "") -> None:
    subject = msg.subject.removeprefix(prefix)
    with telemetry.process_span(subject, getattr(msg, "headers", None)) as span:
        ok = apply(store, subject, msg.data)
        if not ok:
            telemetry.mark_error(span, "invalid event")
        telemetry.events.add(1, {"subject": subject, "applied": str(ok).lower()})


class OrdersProjection:
    """Replays then follows the ORDERS stream with an ordered (ephemeral) consumer."""

    def __init__(
        self, url: str, store: AnalyticsStore, *, stream: str = STREAM, prefix: str = ""
    ) -> None:
        self._url = url
        self._store = store
        self._stream = stream
        self._prefix = prefix  # subject prefix, for isolated integration tests
        self._nc: Any = None
        self._sub: Any = None
        self._task: asyncio.Task[None] | None = None
        self.caught_up = False

    @property
    def connected(self) -> bool:
        return bool(self._nc is not None and self._nc.is_connected)

    async def start(self) -> None:
        import nats

        self._nc = await nats.connect(self._url, name="analytics", max_reconnect_attempts=-1)
        self._task = asyncio.create_task(self._subscribe(), name="orders-projection")

    async def _subscribe(self) -> None:
        from nats.js.api import DeliverPolicy
        from nats.js.errors import NotFoundError

        js = self._nc.jetstream()
        delay = 0.5
        while True:
            try:
                info = await js.stream_info(self._stream)
                break
            except NotFoundError:
                # No stream means no order yet: nothing to replay, the (empty) figures are right.
                self.caught_up = True
                log.warning("stream %s not found yet, retrying in %.1fs", self._stream, delay)
                await asyncio.sleep(delay)
                delay = min(delay * 2, 10)
        if info.state.messages == 0:
            self.caught_up = True

        async def on_message(msg: Any) -> None:
            await handle(msg, self._store, self._prefix)
            if not self.caught_up and msg.metadata.num_pending == 0:
                self.caught_up = True
                log.info("replay of %s complete, following new events", self._stream)

        # Ordered consumer: no ack, flow control and automatic recreation after a gap or a
        # lost server, in stream order.
        self._sub = await js.subscribe(
            self._prefix + SUBJECTS,
            stream=self._stream,
            ordered_consumer=True,
            deliver_policy=DeliverPolicy.ALL,
            cb=on_message,
        )
        log.info("replaying %s (%d messages)", self._stream, info.state.messages)

    async def stop(self) -> None:
        if self._task is not None:
            self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._task
        if self._nc is not None:
            await self._nc.drain()
