"""Inventory domain: stock levels and all-or-nothing reservations."""

from __future__ import annotations

import threading
from dataclasses import dataclass, field


class InventoryError(Exception):
    """Base class for inventory errors."""


class UnknownSkuError(InventoryError):
    def __init__(self, sku: str) -> None:
        super().__init__(f"unknown sku {sku!r}")
        self.sku = sku


class InsufficientStockError(InventoryError):
    def __init__(self, shortages: dict[str, int]) -> None:
        details = ", ".join(f"{sku} (missing {n})" for sku, n in sorted(shortages.items()))
        super().__init__(f"insufficient stock: {details}")
        self.shortages = shortages


class ReservationNotFoundError(InventoryError):
    def __init__(self, order_id: str) -> None:
        super().__init__(f"no reservation for order {order_id!r}")
        self.order_id = order_id


@dataclass(frozen=True)
class Reservation:
    order_id: str
    lines: dict[str, int]


@dataclass
class StockLevel:
    sku: str
    on_hand: int
    reserved: int = 0

    @property
    def available(self) -> int:
        return self.on_hand - self.reserved


@dataclass
class InventoryStore:
    """Thread-safe in-memory store. Reservations are idempotent per order id."""

    _stock: dict[str, StockLevel] = field(default_factory=dict)
    _reservations: dict[str, Reservation] = field(default_factory=dict)
    _lock: threading.Lock = field(default_factory=threading.Lock)

    def set_stock(self, sku: str, on_hand: int) -> StockLevel:
        if on_hand < 0:
            raise ValueError("on_hand must be >= 0")
        with self._lock:
            level = self._stock.get(sku)
            if level is None:
                level = StockLevel(sku=sku, on_hand=on_hand)
                self._stock[sku] = level
            else:
                if on_hand < level.reserved:
                    raise InsufficientStockError({sku: level.reserved - on_hand})
                level.on_hand = on_hand
            return StockLevel(level.sku, level.on_hand, level.reserved)

    def get(self, sku: str) -> StockLevel:
        with self._lock:
            level = self._stock.get(sku)
            if level is None:
                raise UnknownSkuError(sku)
            return StockLevel(level.sku, level.on_hand, level.reserved)

    def reserve(self, order_id: str, lines: dict[str, int]) -> tuple[Reservation, bool]:
        """Reserve every line or none. Returns (reservation, created)."""
        with self._lock:
            existing = self._reservations.get(order_id)
            if existing is not None:
                return existing, False
            shortages: dict[str, int] = {}
            for sku, qty in lines.items():
                level = self._stock.get(sku)
                if level is None:
                    raise UnknownSkuError(sku)
                if level.available < qty:
                    shortages[sku] = qty - level.available
            if shortages:
                raise InsufficientStockError(shortages)
            for sku, qty in lines.items():
                self._stock[sku].reserved += qty
            reservation = Reservation(order_id=order_id, lines=dict(lines))
            self._reservations[order_id] = reservation
            return reservation, True

    def release(self, order_id: str) -> Reservation:
        with self._lock:
            reservation = self._reservations.pop(order_id, None)
            if reservation is None:
                raise ReservationNotFoundError(order_id)
            for sku, qty in reservation.lines.items():
                self._stock[sku].reserved -= qty
            return reservation


DEMO_STOCK = {"SKU-1001": 120, "SKU-1002": 15, "SKU-1003": 40}
