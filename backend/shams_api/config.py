"""Settings from environment variables (12-factor, no secrets needed)."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class Settings:
    data_dir: Path
    db_path: Path
    forecast_url: str = "https://api.open-meteo.com/v1/forecast"
    air_quality_url: str = "https://air-quality-api.open-meteo.com/v1/air-quality"
    timezone: str = "Africa/Khartoum"
    forecast_days: int = 4
    air_quality_days: int = 5
    # Open-Meteo free tier: non-commercial, < 10,000 calls/day. Stay well under.
    daily_call_budget: int = 9000
    # Seconds a live /now reading is reused before calling Open-Meteo again.
    now_ttl_s: int = 900
    request_timeout_s: float = 20.0

    @staticmethod
    def from_env() -> Settings:
        data = Path(os.environ.get("SHAMS_DATA", _ROOT / "data"))
        db = Path(os.environ.get("SHAMS_DB", _ROOT / "backend" / "shams.sqlite3"))
        return Settings(
            data_dir=data,
            db_path=db,
            daily_call_budget=int(os.environ.get("SHAMS_CALL_BUDGET", "9000")),
        )
