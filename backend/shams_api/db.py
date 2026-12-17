"""Postgres storage (Neon in production). Tables are created on start.

No IP address, user agent or request metadata is stored: only the
allowlisted payload, the time it arrived, and its anomaly status.
"""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import psycopg
from psycopg.rows import dict_row

from .schema import Contribution

SCHEMA = """
CREATE TABLE IF NOT EXISTS contributions (
    id              BIGSERIAL PRIMARY KEY,
    received_at     TIMESTAMPTZ NOT NULL,
    install_id      TEXT NOT NULL,
    app_version     TEXT NOT NULL,
    state           TEXT NOT NULL,
    city            TEXT NOT NULL,
    month           SMALLINT NOT NULL,
    year            SMALLINT NOT NULL,
    chemistry       TEXT NOT NULL,
    bank_v          REAL NOT NULL,
    label_wh        INTEGER NOT NULL,
    age_band        TEXT NOT NULL,
    location        TEXT NOT NULL,
    capacity_ratio  REAL NOT NULL,
    outcome         TEXT NOT NULL,
    system_kwp      REAL,
    sizing_status   TEXT,
    safety_warnings JSONB,
    -- counted | not_counted (rate limit) | excluded (implausible) | held (manual review)
    status          TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS contributions_install ON contributions (install_id, received_at);
CREATE INDEX IF NOT EXISTS contributions_place ON contributions (state, city, received_at);

-- Installer-code purchases (direct build, paid through Polar). No IP, no card data, no family data.
CREATE TABLE IF NOT EXISTS orders (
    id              TEXT PRIMARY KEY,
    token_sha256    TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL,
    plan_id         TEXT NOT NULL,
    plan_days       INTEGER NOT NULL,
    amount          INTEGER NOT NULL,
    currency        TEXT NOT NULL,
    report_name     TEXT NOT NULL,
    checkout_id     TEXT,
    livemode        BOOLEAN NOT NULL DEFAULT FALSE,
    paid_at         TIMESTAMPTZ,
    code            TEXT,
    expires         DATE
);
-- Tables created before the switch to Polar lack checkout_id.
ALTER TABLE orders ADD COLUMN IF NOT EXISTS checkout_id TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS orders_checkout ON orders (checkout_id);
"""

MAX_PER_ID_30_DAYS = 3
MAX_PLAUSIBLE_RATIO = 1.15
IDENTICAL_IDS_FOR_REVIEW = 5


def utcnow() -> datetime:
    return datetime.now(UTC)


def _week(t: datetime) -> tuple[int, int]:
    iso = t.isocalendar()
    return iso.year, iso.week


class Store:
    def __init__(self, url: str):
        self.url = url

    def connect(self) -> psycopg.Connection:
        return psycopg.connect(self.url, row_factory=dict_row, connect_timeout=10)

    def create_tables(self) -> None:
        with self.connect() as c:
            c.execute(SCHEMA)

    def ping(self) -> bool:
        try:
            with self.connect() as c:
                return c.execute("SELECT 1 AS ok").fetchone()["ok"] == 1
        except psycopg.Error:
            return False

    def add(self, p: Contribution, now: datetime | None = None) -> str:
        """Stores a contribution and returns its status (server-side anomaly rules)."""
        t = now or utcnow()
        with self.connect() as c, c.transaction():
            # Serialise inserts per install ID and per place so concurrent
            # requests cannot both slip under a limit.
            c.execute("SELECT pg_advisory_xact_lock(hashtext(%s))", (p.install_id,))
            c.execute("SELECT pg_advisory_xact_lock(hashtext(%s))", (f"{p.state}/{p.city}",))
            recent = c.execute(
                "SELECT count(*) AS n FROM contributions WHERE install_id = %s AND received_at > %s "
                "AND status <> 'not_counted'",
                (p.install_id, t - timedelta(days=30)),
            ).fetchone()["n"]
            if p.capacity_ratio > MAX_PLAUSIBLE_RATIO:
                status = "excluded"
            elif recent >= MAX_PER_ID_30_DAYS:
                status = "not_counted"
            else:
                status = "counted"
            c.execute(
                """INSERT INTO contributions (received_at, install_id, app_version, state, city, month, year,
                   chemistry, bank_v, label_wh, age_band, location, capacity_ratio, outcome, system_kwp,
                   sizing_status, safety_warnings, status)
                   VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
                (
                    t,
                    p.install_id,
                    p.app_version,
                    p.state,
                    p.city,
                    p.month,
                    p.year,
                    p.chemistry,
                    p.bank_v,
                    p.label_wh,
                    p.age_band,
                    p.location,
                    p.capacity_ratio,
                    p.outcome,
                    p.system_kwp,
                    p.sizing_status,
                    json.dumps(p.safety_warnings) if p.safety_warnings is not None else None,
                    status,
                ),
            )
            if status == "counted":
                status = self._hold_identical(c, p, t) or status
        return status

    def _hold_identical(self, c: psycopg.Connection, p: Contribution, t: datetime) -> str | None:
        """5+ different install IDs with an identical result in one city and
        week → all of them are held for manual review. REAL columns are
        compared with ::real parameters (a float8 0.55 never equals a stored
        float4 0.55)."""
        y, w = _week(t)
        start = datetime.fromisocalendar(y, w, 1).replace(tzinfo=UTC)
        same = """FROM contributions WHERE state = %s AND city = %s AND received_at >= %s AND received_at < %s
                  AND capacity_ratio = %s::real AND chemistry = %s AND bank_v = %s::real AND label_wh = %s
                  AND status IN ('counted', 'held')"""
        args = (p.state, p.city, start, start + timedelta(days=7), p.capacity_ratio, p.chemistry, p.bank_v, p.label_wh)
        ids = c.execute(f"SELECT count(DISTINCT install_id) AS n {same}", args).fetchone()["n"]
        if ids >= IDENTICAL_IDS_FOR_REVIEW:
            c.execute(f"UPDATE contributions SET status = 'held' WHERE id IN (SELECT id {same})", args)
            return "held"
        return None

    # ---------------------------------------------------------------- orders

    def create_order(self, o: dict) -> None:
        with self.connect() as c:
            c.execute(
                """INSERT INTO orders (id, token_sha256, created_at, plan_id, plan_days, amount, currency,
                   report_name, livemode) VALUES (%(id)s, %(token_sha256)s, %(created_at)s, %(plan_id)s,
                   %(plan_days)s, %(amount)s, %(currency)s, %(report_name)s, %(livemode)s)""",
                o,
            )

    def set_session(self, order_id: str, session_id: str) -> None:
        with self.connect() as c:
            c.execute("UPDATE orders SET checkout_id = %s WHERE id = %s", (session_id, order_id))

    def order(self, order_id: str) -> dict | None:
        with self.connect() as c:
            return c.execute("SELECT * FROM orders WHERE id = %s", (order_id,)).fetchone()

    def order_by_checkout(self, checkout_id: str) -> dict | None:
        with self.connect() as c:
            return c.execute("SELECT * FROM orders WHERE checkout_id = %s", (checkout_id,)).fetchone()

    def mark_paid(self, order_id: str, code: str, expires, now: datetime) -> dict:
        """Stores the code once; a repeated webhook or poll keeps the first code."""
        with self.connect() as c, c.transaction():
            c.execute(
                "UPDATE orders SET code = %s, expires = %s, paid_at = %s WHERE id = %s AND code IS NULL",
                (code, expires, now, order_id),
            )
            return c.execute("SELECT * FROM orders WHERE id = %s", (order_id,)).fetchone()

    def rows(self) -> list[dict]:
        with self.connect() as c:
            return c.execute("SELECT * FROM contributions ORDER BY id").fetchall()

    def columns(self) -> list[str]:
        with self.connect() as c:
            return [
                r["column_name"]
                for r in c.execute(
                    "SELECT column_name FROM information_schema.columns WHERE table_name = 'contributions'"
                ).fetchall()
            ]
