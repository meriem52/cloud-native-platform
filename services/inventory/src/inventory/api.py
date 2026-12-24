"""HTTP API of the inventory service."""

from __future__ import annotations

from collections import Counter
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Annotated

from fastapi import FastAPI, HTTPException, Path, Request, Response, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from inventory import telemetry
from inventory.config import Settings
from inventory.domain import (
    DEMO_STOCK,
    InsufficientStockError,
    InventoryStore,
    ReservationNotFoundError,
    UnknownSkuError,
)
from inventory.events import OrderCreatedConsumer

Sku = Annotated[str, Path(min_length=1, max_length=64)]


class StockUpdate(BaseModel):
    on_hand: int = Field(ge=0, le=1_000_000)


class StockOut(BaseModel):
    sku: str
    on_hand: int
    reserved: int
    available: int


class ReservationLine(BaseModel):
    sku: str = Field(min_length=1, max_length=64)
    quantity: int = Field(ge=1, le=1000)


class ReservationIn(BaseModel):
    order_id: str = Field(min_length=1, max_length=64)
    items: list[ReservationLine] = Field(min_length=1, max_length=50)


class ReservationOut(BaseModel):
    order_id: str
    lines: dict[str, int]


def create_app(settings: Settings | None = None, store: InventoryStore | None = None) -> FastAPI:
    settings = settings or Settings()
    store = store or InventoryStore()
    if settings.seed_demo_data:
        for sku, qty in DEMO_STOCK.items():
            store.set_stock(sku, qty)

    consumer = OrderCreatedConsumer(settings.nats_url, store) if settings.nats_url else None

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        if consumer is not None:
            await consumer.start()
        yield
        app.state.ready = False
        if consumer is not None:
            await consumer.stop()

    app = FastAPI(title="ShopFlow Inventory API", version="0.1.0", lifespan=lifespan)
    telemetry.setup(app, version=settings.version)
    app.state.store = store
    app.state.ready = True

    @app.exception_handler(UnknownSkuError)
    async def _unknown_sku(_: Request, exc: UnknownSkuError) -> JSONResponse:
        return JSONResponse(status_code=404, content={"error": str(exc)})

    @app.exception_handler(InsufficientStockError)
    async def _insufficient(_: Request, exc: InsufficientStockError) -> JSONResponse:
        return JSONResponse(
            status_code=409, content={"error": str(exc), "shortages": exc.shortages}
        )

    @app.exception_handler(ReservationNotFoundError)
    async def _no_reservation(_: Request, exc: ReservationNotFoundError) -> JSONResponse:
        return JSONResponse(status_code=404, content={"error": str(exc)})

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/readyz")
    async def readyz(response: Response) -> dict[str, str]:
        if not app.state.ready:
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
            return {"status": "shutting down"}
        if consumer is not None and not consumer.connected:
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
            return {"status": "event bus unavailable"}
        return {"status": "ready"}

    @app.get("/v1/stock/{sku}")
    async def get_stock(sku: Sku) -> StockOut:
        level = store.get(sku)
        return StockOut(
            sku=level.sku, on_hand=level.on_hand, reserved=level.reserved, available=level.available
        )

    @app.put("/v1/stock/{sku}")
    async def put_stock(sku: Sku, body: StockUpdate) -> StockOut:
        level = store.set_stock(sku, body.on_hand)
        return StockOut(
            sku=level.sku, on_hand=level.on_hand, reserved=level.reserved, available=level.available
        )

    @app.post("/v1/reservations", status_code=status.HTTP_201_CREATED)
    async def reserve(body: ReservationIn, response: Response) -> ReservationOut:
        counts = Counter(line.sku for line in body.items)
        duplicated = sorted(sku for sku, n in counts.items() if n > 1)
        if duplicated:
            raise HTTPException(status_code=422, detail=f"duplicated sku: {', '.join(duplicated)}")
        reservation, created = store.reserve(
            body.order_id, {line.sku: line.quantity for line in body.items}
        )
        if not created:
            response.status_code = status.HTTP_200_OK
        return ReservationOut(order_id=reservation.order_id, lines=reservation.lines)

    @app.delete("/v1/reservations/{order_id}", status_code=status.HTTP_204_NO_CONTENT)
    async def release(order_id: str) -> Response:
        store.release(order_id)
        return Response(status_code=status.HTTP_204_NO_CONTENT)

    return app
