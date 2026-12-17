"""Installer-code purchase: Polar is mocked; nothing calls Polar.

Most tests use an in-memory order store, so they run without Postgres; the
last one checks the orders table on the real database (CI)."""

from __future__ import annotations

import base64
import json
import time
from datetime import UTC, date, datetime

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from shams_api.config import PaySettings, Settings
from shams_api.db import Store
from shams_api.main import create_app
from shams_api.payments import Payments, parse_plans, sign_code, sign_webhook, verify_webhook, webhook_keys

from .conftest import DATA, URL

KEY = Ed25519PrivateKey.generate()
PEM = KEY.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
PLANS = json.dumps(
    [
        {"id": "y1", "label": "1 year", "days": 365, "amount": 2500, "currency": "usd", "product": "prod-y1"},
        {"id": "m6", "label": "6 months", "days": 182, "amount": 1500, "currency": "usd", "product": "prod-m6"},
    ]
)
WHSEC = "whsec_" + base64.b64encode(b"0123456789abcdef0123456789abcdef").decode()


def unb64(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def check_code(code: str) -> dict:
    """The app's check: SHI1.<payload>.<sig>, Ed25519 over the payload bytes."""
    prefix, p, sig = code.split(".")
    assert prefix == "SHI1"
    KEY.public_key().verify(unb64(sig), unb64(p))
    return json.loads(unb64(p))


def settings(**over) -> PaySettings:
    base = {
        "polar_token": "polar_oat_test",
        "polar_server": "sandbox",
        "webhook_secret": WHSEC,
        "private_key_pem": PEM.decode(),
        "plans_json": PLANS,
        "site_url": "https://example.github.io/shams",
    }
    base.update(over)
    return PaySettings(**base)


class FakePolar:
    def __init__(self):
        self.checkouts: dict[str, dict] = {}
        self.fail = False

    def create_checkout(self, order_id, plan, site_url):
        if self.fail:
            raise httpx.ConnectError("down")
        cid = f"chk-{len(self.checkouts) + 1}"
        self.checkouts[cid] = {
            "id": cid,
            "url": f"https://sandbox.polar.sh/checkout/{cid}",
            "status": "open",
            "products": [plan.product],
            "metadata": {"shams_order": order_id},
            "success_url": f"{site_url}/paid.html",
        }
        return {"id": cid, "url": self.checkouts[cid]["url"]}

    def checkout_paid(self, cid):
        if self.fail:
            raise httpx.ConnectError("down")
        return self.checkouts[cid]["status"] == "succeeded"


class MemoryStore(Store):
    """Orders in memory; contributions untouched."""

    def __init__(self):
        self.orders: dict[str, dict] = {}

    def create_tables(self):
        pass

    def create_order(self, o):
        self.orders[o["id"]] = {**o, "checkout_id": None, "paid_at": None, "code": None, "expires": None}

    def set_session(self, order_id, session_id):
        self.orders[order_id]["checkout_id"] = session_id

    def order_by_checkout(self, checkout_id):
        o = next((o for o in self.orders.values() if o["checkout_id"] == checkout_id), None)
        return dict(o) if o else None

    def order(self, order_id):
        o = self.orders.get(order_id)
        return dict(o) if o else None

    def mark_paid(self, order_id, code, expires, now):
        o = self.orders[order_id]
        if o["code"] is None:
            o.update(code=code, expires=expires, paid_at=now)
        return dict(o)


@pytest.fixture
def shop():
    polar = FakePolar()
    st = MemoryStore()
    s = Settings(database_url="unused", data_dir=DATA, pay=settings())
    app = create_app(s, st, Payments(s.pay, provider=polar))
    with TestClient(app) as client:
        yield client, polar, st


def signed(event: dict, secret: str = WHSEC, t: int | None = None, msg_id: str = "msg_1") -> tuple[bytes, dict]:
    body = json.dumps(event).encode()
    ts = str(t or int(time.time()))
    key = webhook_keys(secret)[0]
    sig = sign_webhook(key, msg_id, ts, body)
    return body, {"webhook-id": msg_id, "webhook-timestamp": ts, "webhook-signature": sig}


def order_paid(checkout_id: str, **data) -> dict:
    return {
        "type": "order.paid",
        "data": {"id": "ord-1", "checkout_id": checkout_id, "status": "paid", "paid": True, **data},
    }


# ------------------------------------------------------------------ units


def test_code_format_matches_issue_script_and_app():
    code = sign_code(KEY, "Al Noor Solar", date(2027, 12, 17), installer_id="abcd")
    assert check_code(code) == {"id": "abcd", "name": "Al Noor Solar", "exp": "2027-12-17"}
    # Arabic names stay readable in the payload (same as issue_code.py).
    assert check_code(sign_code(KEY, "شمس للطاقة", date(2027, 1, 1)))["name"] == "شمس للطاقة"


def test_webhook_signature_standard_webhooks():
    body, h = signed({"type": "x"})
    assert verify_webhook(body, h, WHSEC)["type"] == "x"
    with pytest.raises(ValueError):
        verify_webhook(body, h, "whsec_" + base64.b64encode(b"another key here").decode())
    with pytest.raises(ValueError):
        verify_webhook(body + b" ", h, WHSEC)
    old_body, old = signed({"type": "x"}, t=int(time.time()) - 3600)
    with pytest.raises(ValueError):
        verify_webhook(old_body, old, WHSEC)
    with pytest.raises(ValueError):
        verify_webhook(body, {"webhook-signature": h["webhook-signature"]}, WHSEC)
    # Several signatures in one header (key rotation): any match is enough.
    h2 = {**h, "webhook-signature": "v1,bm9wZQ== " + h["webhook-signature"]}
    assert verify_webhook(body, h2, WHSEC)["type"] == "x"


def test_webhook_secret_from_before_september_2026():
    # Older Polar endpoints: the key is the UTF-8 bytes of the whole secret string.
    legacy = "whsec_notbase64!!"
    body = b'{"type":"x"}'
    ts = str(int(time.time()))
    h = {"webhook-id": "m", "webhook-timestamp": ts, "webhook-signature": sign_webhook(legacy.encode(), "m", ts, body)}
    assert verify_webhook(body, h, legacy)["type"] == "x"


def test_plans_parse_and_validate():
    assert [p.id for p in parse_plans(PLANS)] == ["y1", "m6"]
    with pytest.raises(ValueError):
        parse_plans('[{"id":"x","label":"x","days":0,"amount":100,"currency":"usd","product":"p"}]')
    with pytest.raises(ValueError):  # no Polar product
        parse_plans('[{"id":"x","label":"x","days":30,"amount":100,"currency":"usd"}]')


def test_closed_until_configured_and_production_needs_commercial_plan():
    assert Payments(PaySettings()).closed_reason() == "not_configured"
    assert Payments(settings(webhook_secret="")).closed_reason() == "not_configured"
    assert Payments(settings(), provider=FakePolar()).closed_reason() is None
    prod = settings(polar_server="production")
    assert Payments(prod, provider=FakePolar()).closed_reason() == "commercial_plan_pending"
    prod_ok = settings(polar_server="production", commercial_confirmed=True)
    assert Payments(prod_ok, provider=FakePolar()).closed_reason() is None


def test_private_key_with_escaped_newlines():
    p = Payments(settings(private_key_pem=PEM.decode().replace("\n", "\\n")), provider=FakePolar())
    assert p.key is not None


# ------------------------------------------------------------------ API


def test_plans_endpoint(shop):
    client, _, _ = shop
    r = client.get("/buy/plans").json()
    assert r["open"] is True
    assert [p["id"] for p in r["plans"]] == ["y1", "m6"]
    # The Polar product ID stays on the server.
    assert r["plans"][0] == {"id": "y1", "label": "1 year", "days": 365, "amount": 2500, "currency": "usd"}


def test_closed_shop_says_why(store_free_app):
    r = store_free_app.get("/buy/plans").json()
    assert r == {"open": False, "reason": "not_configured", "plans": []}
    assert store_free_app.post("/buy", json={"plan": "y1", "name": "A"}).status_code == 503


@pytest.fixture
def store_free_app():
    s = Settings(database_url="unused", data_dir=DATA)
    with TestClient(create_app(s, MemoryStore())) as client:
        yield client


def test_buy_then_webhook_delivers_a_valid_code(shop):
    client, polar, st = shop
    r = client.post("/buy", json={"plan": "y1", "name": "  Al Noor Solar "})
    assert r.status_code == 201
    b = r.json()
    assert b["url"].startswith("https://sandbox.polar.sh/checkout/")
    order = st.orders[b["order"]]
    # Only a hash of the token is stored; the name is not sent to Polar.
    assert order["token_sha256"] != b["token"] and len(order["token_sha256"]) == 64
    assert "Al Noor" not in json.dumps(polar.checkouts)
    assert polar.checkouts[order["checkout_id"]]["products"] == ["prod-y1"]

    status = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert status == {"status": "pending"}

    body, h = signed(order_paid(order["checkout_id"]))
    assert client.post("/payments/webhook", content=body, headers=h).status_code == 200

    paid = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert paid["status"] == "paid"
    claims = check_code(paid["code"])
    assert claims["name"] == "Al Noor Solar"
    # The server dates codes in UTC.
    assert (date.fromisoformat(claims["exp"]) - datetime.now(UTC).date()).days == 365
    assert paid["expires"] == claims["exp"]

    # A repeated webhook keeps the first code.
    client.post("/payments/webhook", content=body, headers=h)
    again = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert again["code"] == paid["code"]


def test_missed_webhook_poll_asks_polar(shop):
    client, polar, st = shop
    b = client.post("/buy", json={"plan": "m6", "name": "Sun Co"}).json()
    cid = st.orders[b["order"]]["checkout_id"]
    polar.checkouts[cid]["status"] = "succeeded"
    r = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert r["status"] == "paid"
    assert check_code(r["code"])["name"] == "Sun Co"


def test_polar_down_on_poll_stays_pending(shop):
    client, polar, _ = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    polar.fail = True
    assert client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json() == {"status": "pending"}
    assert client.post("/buy", json={"plan": "y1", "name": "A"}).status_code == 502


def test_wrong_token_or_order_is_404(shop):
    client, _, _ = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    assert client.get(f"/buy/{b['order']}", headers={"x-order-token": "nope"}).status_code == 404
    assert client.get(f"/buy/{b['order']}").status_code == 404
    assert client.get("/buy/unknown", headers={"x-order-token": b["token"]}).status_code == 404


def test_bad_requests_rejected(shop):
    client, _, _ = shop
    assert client.post("/buy", json={"plan": "zz", "name": "A"}).status_code == 422
    assert client.post("/buy", json={"plan": "y1", "name": "   "}).status_code == 422
    assert client.post("/buy", json={"plan": "y1", "name": "x" * 61}).status_code == 422
    assert client.post("/buy", json={"plan": "y1", "name": "A", "phone": "1"}).status_code == 422


def test_forged_or_unpaid_webhook_issues_nothing(shop):
    client, polar, st = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    cid = st.orders[b["order"]]["checkout_id"]
    forged = "whsec_" + base64.b64encode(b"not the shop's key at all!!").decode()
    body, h = signed(order_paid(cid), secret=forged)
    assert client.post("/payments/webhook", content=body, headers=h).status_code == 400
    for event in (
        order_paid(cid, status="pending", paid=False),
        {"type": "order.created", "data": {"checkout_id": cid, "status": "pending"}},
        {"type": "checkout.updated", "data": {"id": cid, "status": "confirmed"}},
        order_paid("chk-someone-else"),
    ):
        body, h = signed(event)
        assert client.post("/payments/webhook", content=body, headers=h).status_code == 200
    assert st.orders[b["order"]]["code"] is None


def test_checkout_succeeded_event_also_delivers(shop):
    client, _, st = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    cid = st.orders[b["order"]]["checkout_id"]
    body, h = signed({"type": "checkout.updated", "data": {"id": cid, "status": "succeeded"}})
    client.post("/payments/webhook", content=body, headers=h)
    assert st.orders[b["order"]]["code"] is not None


# ------------------------------------------------------------- Postgres


def test_orders_table_round_trip(store: Store):
    with store.connect() as c:
        c.execute("DROP TABLE IF EXISTS orders")
    store.create_tables()
    polar = FakePolar()
    s = Settings(database_url=URL, data_dir=DATA, pay=settings())
    with TestClient(create_app(s, store, Payments(s.pay, provider=polar))) as client:
        b = client.post("/buy", json={"plan": "y1", "name": "Al Noor Solar"}).json()
        polar.checkouts[store.order(b["order"])["checkout_id"]]["status"] = "succeeded"
        r = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert check_code(r["code"])["name"] == "Al Noor Solar"
    cols = {
        r["column_name"]
        for r in store.connect()
        .execute("SELECT column_name FROM information_schema.columns WHERE table_name = 'orders'")
        .fetchall()
    }
    assert not any("ip" == c or "addr" in c or "agent" in c for c in cols)


def test_standard_webhooks_published_vector():
    # Test vector from the Standard Webhooks specification (Polar uses it).
    key = webhook_keys("whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw")[0]
    sig = sign_webhook(key, "msg_p5jXN8AQM9LWM0D4loKWxJek", "1614265330", b'{"test": 2432232314}')
    assert sig == "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE="


def test_bad_payment_settings_close_payment_but_not_the_api():
    # E.g. plans from before the Polar switch (no product ID): /health and
    # /contribute must still start.
    stale = '[{"id":"y1","label":"1 year","days":365,"amount":2500,"currency":"usd"}]'
    p = Payments(settings(plans_json=stale), provider=FakePolar())
    assert p.closed_reason() == "config_error"
    assert Payments(settings(private_key_pem="not a key"), provider=FakePolar()).closed_reason() == "config_error"
    assert Payments(settings(plans_json="{not json"), provider=FakePolar()).closed_reason() == "config_error"
    s = Settings(database_url="unused", data_dir=DATA, pay=settings(plans_json=stale))
    with TestClient(create_app(s, MemoryStore())) as client:
        assert client.get("/buy/plans").json() == {"open": False, "reason": "config_error", "plans": []}
        assert client.post("/buy", json={"plan": "y1", "name": "A"}).status_code == 503


def test_orders_table_from_before_polar_is_migrated(store: Store):
    with store.connect() as c:
        c.execute("DROP TABLE IF EXISTS orders")
        c.execute(
            """CREATE TABLE orders (id TEXT PRIMARY KEY, token_sha256 TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL,
               plan_id TEXT NOT NULL, plan_days INTEGER NOT NULL, amount INTEGER NOT NULL, currency TEXT NOT NULL,
               report_name TEXT NOT NULL, stripe_session TEXT, livemode BOOLEAN NOT NULL DEFAULT FALSE,
               paid_at TIMESTAMPTZ, code TEXT, expires DATE)"""
        )
    store.create_tables()
    store.create_tables()  # idempotent
    with store.connect() as c:
        cols = {
            r["column_name"]
            for r in c.execute(
                "SELECT column_name FROM information_schema.columns WHERE table_name = 'orders'"
            ).fetchall()
        }
    assert "checkout_id" in cols
