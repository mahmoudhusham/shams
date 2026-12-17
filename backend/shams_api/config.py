"""Settings from environment variables. No secrets live in the repo."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class Settings:
    database_url: str
    data_dir: Path

    @staticmethod
    def from_env() -> Settings:
        url = os.environ.get("DATABASE_URL", "").strip()
        if not url:
            raise RuntimeError("DATABASE_URL is not set (Neon Postgres connection string)")
        return Settings(database_url=url, data_dir=Path(os.environ.get("SHAMS_DATA", _ROOT / "data")))
