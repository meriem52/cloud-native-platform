from __future__ import annotations

from collections.abc import Iterator

import pytest

from analytics.store import AnalyticsStore


@pytest.fixture
def store() -> Iterator[AnalyticsStore]:
    s = AnalyticsStore()
    yield s
    s.close()
