"""Tests run against a real Postgres (CI: service container; locally:
`docker run -d -p 5432:5432 -e POSTGRES_PASSWORD=shams postgres:16`) given by
TEST_DATABASE_URL."""

from __future__ import annotations

import os
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from shams_api.config import Settings
from shams_api.db import Store
from shams_api.main import create_app

DATA = Path(__file__).resolve().parents[2] / "data"
URL = os.environ.get("TEST_DATABASE_URL", "postgresql://postgres:shams@localhost:5432/postgres")


@pytest.fixture
def store() -> Store:
    st = Store(URL)
    if not st.ping():
        pytest.fail(f"Postgres not reachable at TEST_DATABASE_URL ({URL})")
    with st.connect() as c:
        c.execute("DROP TABLE IF EXISTS contributions")
    st.create_tables()
    return st


@pytest.fixture
def api(store: Store):
    app = create_app(Settings(database_url=URL, data_dir=DATA), store)
    with TestClient(app) as client:
        yield client


def payload(**over) -> dict:
    p = {
        "install_id": "0123456789abcdef0123456789abcdef",
        "app_version": "1.1.0",
        "state": "Khartoum",
        "city": "Omdurman",
        "month": 12,
        "year": 2026,
        "chemistry": "gel",
        "bank_v": 24,
        "label_wh": 5000,
        "age_band": "2-4",
        "location": "hotRoom",
        "capacity_ratio": 0.55,
        "outcome": "muchLess",
        "system_kwp": 2.0,
        "sizing_status": "batteryShort",
        "safety_warnings": {"overVoltage": True, "overload": False},
    }
    p.update(over)
    return {k: v for k, v in p.items() if v is not None}
