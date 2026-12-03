from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from shams_api.config import Settings
from shams_api.db import Store
from shams_api.main import create_app
from shams_api.openmeteo import OpenMeteo

DATA = Path(__file__).resolve().parents[2] / "data"


def fake_forecast(start: datetime, days: int = 5) -> dict:
    times = [(start + timedelta(hours=i)).strftime("%Y-%m-%dT%H:%M") for i in range(24 * days)]
    sun = [max(0.0, 900 - abs((i % 24) - 12) * 150) for i in range(len(times))]
    return {
        "hourly": {
            "time": times,
            "global_tilted_irradiance": sun,
            "temperature_2m": [25 + s / 100 for s in sun],
            "precipitation": [0.0] * len(times),
            "wind_gusts_10m": [20.0] * len(times),
        },
        "daily": {
            "time": [(start + timedelta(days=d)).strftime("%Y-%m-%d") for d in range(days)],
            "sunrise": [
                (start + timedelta(days=d, hours=6, minutes=15)).strftime("%Y-%m-%dT%H:%M") for d in range(days)
            ],
            "sunset": [
                (start + timedelta(days=d, hours=17, minutes=35)).strftime("%Y-%m-%dT%H:%M") for d in range(days)
            ],
        },
    }


def fake_air(start: datetime, days: int = 5) -> dict:
    times = [(start + timedelta(hours=i)).strftime("%Y-%m-%dT%H:%M") for i in range(24 * days)]
    return {"hourly": {"time": times, "aerosol_optical_depth": [0.5] * len(times), "dust": [60.0] * len(times)}}


class Recorder:
    """httpx MockTransport that answers like Open-Meteo and records calls."""

    def __init__(self, start: datetime, fail: set[str] | None = None):
        self.start = start
        self.fail = fail or set()
        self.calls: list[httpx.Request] = []

    def __call__(self, req: httpx.Request) -> httpx.Response:
        self.calls.append(req)
        kind = "air" if "air-quality" in req.url.host else ("current" if "current" in req.url.params else "forecast")
        if kind in self.fail:
            return httpx.Response(502, json={"error": True})
        if kind == "air":
            return httpx.Response(200, json=fake_air(self.start))
        if kind == "current":
            return httpx.Response(
                200,
                json={
                    "current": {"time": "2026-12-03T12:00", "global_tilted_irradiance": 870.0, "temperature_2m": 31.5}
                },
            )
        return httpx.Response(200, json=fake_forecast(self.start))


@pytest.fixture
def start() -> datetime:
    from shams_api.main import local_now

    n = local_now()
    return datetime(n.year, n.month, n.day) - timedelta(days=1)


@pytest.fixture
def settings(tmp_path: Path) -> Settings:
    return Settings(data_dir=DATA, db_path=tmp_path / "t.sqlite3", daily_call_budget=9000)


@pytest.fixture
def store(settings: Settings) -> Store:
    return Store(settings.db_path)


@pytest.fixture
def recorder(start: datetime) -> Recorder:
    return Recorder(start)


@pytest.fixture
def om(settings: Settings, store: Store, recorder: Recorder) -> OpenMeteo:
    return OpenMeteo(settings, store, httpx.Client(transport=httpx.MockTransport(recorder)))


@pytest.fixture
def api(settings: Settings, store: Store, om: OpenMeteo) -> TestClient:
    return TestClient(create_app(settings, store, om))
