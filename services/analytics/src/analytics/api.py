"""HTTP API of the analytics service (read-only)."""

from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import date
from typing import Annotated

from fastapi import FastAPI, Query, Response, status
from pydantic import BaseModel

from analytics import demo, telemetry
from analytics.config import Settings
from analytics.events import OrdersProjection
from analytics.store import AnalyticsStore


class SummaryOut(BaseModel):
    orders: int
    reserved: int
    rejected: int
    pending: int
    revenue_cents: int
    average_order_cents: int
    rejection_rate: float


class DailyOut(BaseModel):
    day: date
    orders: int
    revenue_cents: int


class ProductOut(BaseModel):
    sku: str
    quantity: int
    orders: int


def create_app(settings: Settings | None = None, store: AnalyticsStore | None = None) -> FastAPI:
    settings = settings or Settings()
    store = store or AnalyticsStore(
        settings.database,
        memory_limit=settings.memory_limit,
        threads=settings.threads,
        temp_directory=settings.temp_directory,
    )
    if settings.seed_demo_data:
        demo.seed(store)
    projection = (
        OrdersProjection(settings.nats_url, store, stream=settings.stream_name)
        if settings.nats_url
        else None
    )

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        if projection is not None:
            await projection.start()
        yield
        app.state.ready = False
        if projection is not None:
            await projection.stop()
        store.close()

    app = FastAPI(
        title="ShopFlow Analytics API",
        version="0.1.0",
        description="Indicateurs des commandes, calculés par DuckDB sur le stream ORDERS.",
        openapi_tags=[
            {"name": "analytics", "description": "Agrégats des commandes (lecture seule)"}
        ],
        lifespan=lifespan,
    )
    telemetry.setup(app, version=settings.version)
    app.state.store = store
    app.state.ready = True

    @app.get("/healthz", include_in_schema=False)
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/readyz", include_in_schema=False)
    async def readyz(response: Response) -> dict[str, str]:
        if not app.state.ready:
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
            return {"status": "shutting down"}
        if projection is not None and not projection.connected:
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
            return {"status": "event bus unavailable"}
        if projection is not None and not projection.caught_up:
            # Partial figures would be wrong, not just late: stay out of the Service until the
            # replay of the stream is complete.
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
            return {"status": "replaying events"}
        return {"status": "ready"}

    # Sync handlers: DuckDB calls block, FastAPI runs them in its thread pool.
    @app.get(
        "/v1/analytics/summary",
        operation_id="getSummary",
        summary="Synthèse des commandes",
        description="Volumes par issue de la saga, chiffre d'affaires, panier moyen, rejets.",
        tags=["analytics"],
    )
    def summary() -> SummaryOut:
        return SummaryOut(**store.summary().__dict__)

    @app.get(
        "/v1/analytics/daily",
        operation_id="getDaily",
        summary="Série quotidienne",
        description="Commandes et chiffre d'affaires par jour UTC, jours sans commande inclus.",
        tags=["analytics"],
    )
    def daily(days: Annotated[int, Query(ge=1, le=90)] = 14) -> list[DailyOut]:
        return [DailyOut(**p.__dict__) for p in store.daily(days)]

    @app.get(
        "/v1/analytics/top-products",
        operation_id="getTopProducts",
        summary="Meilleures ventes",
        description="Produits classés par quantité réservée.",
        tags=["analytics"],
    )
    def top_products(limit: Annotated[int, Query(ge=1, le=50)] = 5) -> list[ProductOut]:
        return [ProductOut(**p.__dict__) for p in store.top_products(limit)]

    @app.get(
        "/v1/analytics/rejections",
        operation_id="getRejections",
        summary="Rejets par motif",
        description="Nombre de commandes rejetées par l'inventaire, par motif.",
        tags=["analytics"],
    )
    def rejections() -> dict[str, int]:
        return store.rejection_reasons()

    return app
