import pytest

from inventory.domain import (
    InsufficientStockError,
    InventoryStore,
    ReservationNotFoundError,
    UnknownSkuError,
)


@pytest.fixture
def store() -> InventoryStore:
    s = InventoryStore()
    s.set_stock("A", 10)
    s.set_stock("B", 2)
    return s


def test_reserve_is_all_or_nothing(store: InventoryStore) -> None:
    with pytest.raises(InsufficientStockError) as exc:
        store.reserve("o1", {"A": 5, "B": 3})
    assert exc.value.shortages == {"B": 1}
    assert store.get("A").reserved == 0


def test_reserve_is_idempotent(store: InventoryStore) -> None:
    _, created = store.reserve("o1", {"A": 4})
    again, created_again = store.reserve("o1", {"A": 4})
    assert created and not created_again
    assert again.lines == {"A": 4}
    assert store.get("A").available == 6


def test_release_returns_stock(store: InventoryStore) -> None:
    store.reserve("o1", {"A": 4, "B": 2})
    store.release("o1")
    assert store.get("A").available == 10
    assert store.get("B").available == 2
    with pytest.raises(ReservationNotFoundError):
        store.release("o1")


def test_unknown_sku(store: InventoryStore) -> None:
    with pytest.raises(UnknownSkuError):
        store.reserve("o1", {"Z": 1})
    with pytest.raises(UnknownSkuError):
        store.get("Z")


def test_cannot_lower_stock_below_reserved(store: InventoryStore) -> None:
    store.reserve("o1", {"A": 8})
    with pytest.raises(InsufficientStockError):
        store.set_stock("A", 5)
    with pytest.raises(ValueError, match="on_hand"):
        store.set_stock("A", -1)
