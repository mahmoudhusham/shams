"""SQLite cache: one row per (area, facing) forecast + a daily call counter."""

from __future__ import annotations

import json
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, date, datetime
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS forecast (
    area TEXT NOT NULL,
    facing TEXT NOT NULL,
    fetched_at TEXT NOT NULL,
    payload TEXT NOT NULL,
    PRIMARY KEY (area, facing)
);
CREATE TABLE IF NOT EXISTS now_cache (
    area TEXT NOT NULL,
    facing TEXT NOT NULL,
    fetched_at TEXT NOT NULL,
    payload TEXT NOT NULL,
    PRIMARY KEY (area, facing)
);
CREATE TABLE IF NOT EXISTS calls (
    day TEXT PRIMARY KEY,
    n INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS refresh_log (
    started_at TEXT NOT NULL,
    finished_at TEXT,
    ok INTEGER NOT NULL DEFAULT 0,
    failed INTEGER NOT NULL DEFAULT 0
);
"""


def utcnow() -> datetime:
    return datetime.now(UTC)


class Store:
    def __init__(self, path: Path | str):
        self.path = str(path)
        if self.path != ":memory:":
            Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self._mem = sqlite3.connect(":memory:", check_same_thread=False) if self.path == ":memory:" else None
        with self.conn() as c:
            c.executescript(SCHEMA)

    @contextmanager
    def conn(self) -> Iterator[sqlite3.Connection]:
        c = self._mem or sqlite3.connect(self.path, timeout=30)
        try:
            yield c
            c.commit()
        finally:
            if self._mem is None:
                c.close()

    # -------------------------------------------------------------- forecast
    def put_forecast(self, area: str, facing: str, payload: dict) -> None:
        with self.conn() as c:
            c.execute(
                "INSERT OR REPLACE INTO forecast VALUES (?, ?, ?, ?)",
                (area, facing, payload["fetched_at"], json.dumps(payload)),
            )

    def get_forecast(self, area: str, facing: str) -> dict | None:
        with self.conn() as c:
            row = c.execute("SELECT payload FROM forecast WHERE area = ? AND facing = ?", (area, facing)).fetchone()
        return json.loads(row[0]) if row else None

    def forecast_stats(self) -> tuple[int, str | None]:
        with self.conn() as c:
            n, oldest = c.execute("SELECT COUNT(*), MIN(fetched_at) FROM forecast").fetchone()
        return n, oldest

    # -------------------------------------------------------------- /now cache
    def put_now(self, area: str, facing: str, payload: dict) -> None:
        with self.conn() as c:
            c.execute(
                "INSERT OR REPLACE INTO now_cache VALUES (?, ?, ?, ?)",
                (area, facing, utcnow().isoformat(), json.dumps(payload)),
            )

    def get_now(self, area: str, facing: str, max_age_s: int) -> dict | None:
        with self.conn() as c:
            row = c.execute(
                "SELECT fetched_at, payload FROM now_cache WHERE area = ? AND facing = ?",
                (area, facing),
            ).fetchone()
        if not row:
            return None
        age = (utcnow() - datetime.fromisoformat(row[0])).total_seconds()
        return json.loads(row[1]) if age <= max_age_s else None

    # -------------------------------------------------------------- call budget
    def calls_today(self, day: date | None = None) -> int:
        d = (day or utcnow().date()).isoformat()
        with self.conn() as c:
            row = c.execute("SELECT n FROM calls WHERE day = ?", (d,)).fetchone()
        return row[0] if row else 0

    def count_call(self, n: int = 1) -> None:
        d = utcnow().date().isoformat()
        with self.conn() as c:
            c.execute(
                "INSERT INTO calls VALUES (?, ?) ON CONFLICT(day) DO UPDATE SET n = n + ?",
                (d, n, n),
            )

    # -------------------------------------------------------------- refresh log
    def log_refresh(self, started: datetime, ok: int, failed: int) -> None:
        with self.conn() as c:
            c.execute(
                "INSERT INTO refresh_log VALUES (?, ?, ?, ?)",
                (started.isoformat(), utcnow().isoformat(), ok, failed),
            )

    def last_refresh(self) -> dict | None:
        with self.conn() as c:
            row = c.execute(
                "SELECT started_at, finished_at, ok, failed FROM refresh_log ORDER BY started_at DESC LIMIT 1"
            ).fetchone()
        if not row:
            return None
        return {"started_at": row[0], "finished_at": row[1], "ok": row[2], "failed": row[3]}
