from pathlib import Path

from analytics.openapi import render

CONTRACT = Path(__file__).resolve().parents[1] / "api" / "openapi.yaml"


def test_committed_contract_is_up_to_date() -> None:
    assert CONTRACT.read_text(encoding="utf-8") == render(), (
        "api/openapi.yaml is stale: run `python -m analytics.openapi > api/openapi.yaml`"
    )
