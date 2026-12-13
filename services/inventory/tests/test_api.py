import pytest
from fastapi.testclient import TestClient

from inventory.api import create_app
from inventory.config import Settings


@pytest.fixture
def client() -> TestClient:
    return TestClient(create_app(Settings(seed_demo_data=True)))


def test_probes(client: TestClient) -> None:
    assert client.get("/healthz").json() == {"status": "ok"}
    assert client.get("/readyz").status_code == 200
    client.app.state.ready = False  # type: ignore[attr-defined]
    assert client.get("/readyz").status_code == 503


def test_stock_crud(client: TestClient) -> None:
    assert client.get("/v1/stock/SKU-1002").json()["available"] == 15
    resp = client.put("/v1/stock/SKU-NEW", json={"on_hand": 7})
    assert resp.status_code == 200
    assert resp.json() == {"sku": "SKU-NEW", "on_hand": 7, "reserved": 0, "available": 7}
    assert client.get("/v1/stock/UNKNOWN").status_code == 404
    assert client.put("/v1/stock/SKU-NEW", json={"on_hand": -1}).status_code == 422


def test_reservation_lifecycle(client: TestClient) -> None:
    body = {"order_id": "o-1", "items": [{"sku": "SKU-1002", "quantity": 10}]}
    assert client.post("/v1/reservations", json=body).status_code == 201
    assert client.post("/v1/reservations", json=body).status_code == 200  # idempotent retry
    assert client.get("/v1/stock/SKU-1002").json()["available"] == 5

    too_much = {"order_id": "o-2", "items": [{"sku": "SKU-1002", "quantity": 6}]}
    resp = client.post("/v1/reservations", json=too_much)
    assert resp.status_code == 409
    assert resp.json()["shortages"] == {"SKU-1002": 1}

    assert client.delete("/v1/reservations/o-1").status_code == 204
    assert client.delete("/v1/reservations/o-1").status_code == 404
    assert client.get("/v1/stock/SKU-1002").json()["available"] == 15


@pytest.mark.parametrize(
    "body",
    [
        {"order_id": "o", "items": []},
        {"order_id": "", "items": [{"sku": "SKU-1001", "quantity": 1}]},
        {"order_id": "o", "items": [{"sku": "SKU-1001", "quantity": 0}]},
        {"order_id": "o", "items": [{"sku": "SKU-1001", "quantity": 1}] * 2},
    ],
)
def test_reservation_validation(client: TestClient, body: dict[str, object]) -> None:
    assert client.post("/v1/reservations", json=body).status_code == 422


def test_unknown_sku_reservation(client: TestClient) -> None:
    body = {"order_id": "o-3", "items": [{"sku": "NOPE", "quantity": 1}]}
    assert client.post("/v1/reservations", json=body).status_code == 404
