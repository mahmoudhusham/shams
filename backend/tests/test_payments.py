"""Installer-code purchase: Stripe Checkout is mocked; nothing calls Stripe.

Most tests use an in-memory order store, so they run without Postgres; the
last one checks the orders table on the real database (CI)."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import time
from datetime import date

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from shams_api.config import PaySettings, Settings
from shams_api.db import Store
from shams_api.main import create_app
from shams_api.payments import Payments, parse_plans, sign_code, verify_webhook

from .conftest import DATA, URL

KEY = Ed25519PrivateKey.generate()
PEM = KEY.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
PLANS = json.dumps(
    [
        {"id": "y1", "label": "1 year", "days": 365, "amount": 2500, "currency": "usd"},
        {"id": "m6", "label": "6 months", "days": 182, "amount": 1500, "currency": "usd"},
    ]
)
WHSEC = "whsec_test123"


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
        "stripe_key": "sk_test_abc",
        "webhook_secret": WHSEC,
        "private_key_pem": PEM.decode(),
        "plans_json": PLANS,
        "site_url": "https://example.github.io/shams",
    }
    base.update(over)
    return PaySettings(**base)


class FakeStripe:
    def __init__(self):
        self.sessions: dict[str, dict] = {}
        self.fail = False

    def create_session(self, order_id, plan, site_url):
        if self.fail:
            raise httpx.ConnectError("down")
        sid = f"cs_test_{len(self.sessions) + 1}"
        self.sessions[sid] = {
            "id": sid,
            "url": f"https://checkout.stripe.com/c/pay/{sid}",
            "payment_status": "unpaid",
            "metadata": {"order": order_id},
            "client_reference_id": order_id,
            "amount_total": plan.amount,
            "success_url": f"{site_url}/paid.html",
        }
        return self.sessions[sid]

    def get_session(self, sid):
        if self.fail:
            raise httpx.ConnectError("down")
        return self.sessions[sid]


class MemoryStore(Store):
    """Orders in memory; contributions untouched."""

    def __init__(self):
        self.orders: dict[str, dict] = {}

    def create_tables(self):
        pass

    def create_order(self, o):
        self.orders[o["id"]] = {**o, "stripe_session": None, "paid_at": None, "code": None, "expires": None}

    def set_session(self, order_id, session_id):
        self.orders[order_id]["stripe_session"] = session_id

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
    stripe = FakeStripe()
    st = MemoryStore()
    s = Settings(database_url="unused", data_dir=DATA, pay=settings())
    app = create_app(s, st, Payments(s.pay, stripe=stripe))
    with TestClient(app) as client:
        yield client, stripe, st


def signed(event: dict, secret: str = WHSEC, t: int | None = None) -> tuple[bytes, str]:
    body = json.dumps(event).encode()
    t = t or int(time.time())
    sig = hmac.new(secret.encode(), f"{t}.".encode() + body, hashlib.sha256).hexdigest()
    return body, f"t={t},v1={sig}"


def completed(session: dict) -> dict:
    return {"type": "checkout.session.completed", "data": {"object": {**session, "payment_status": "paid"}}}


# ------------------------------------------------------------------ units


def test_code_format_matches_issue_script_and_app():
    code = sign_code(KEY, "Al Noor Solar", date(2027, 12, 17), installer_id="abcd")
    assert check_code(code) == {"id": "abcd", "name": "Al Noor Solar", "exp": "2027-12-17"}
    # Arabic names stay readable in the payload (same as issue_code.py).
    assert check_code(sign_code(KEY, "شمس للطاقة", date(2027, 1, 1)))["name"] == "شمس للطاقة"


def test_webhook_signature():
    body, header = signed({"type": "x"})
    assert verify_webhook(body, header, WHSEC)["type"] == "x"
    with pytest.raises(ValueError):
        verify_webhook(body, header, "whsec_other")
    with pytest.raises(ValueError):
        verify_webhook(body + b" ", header, WHSEC)
    old_body, old = signed({"type": "x"}, t=int(time.time()) - 3600)
    with pytest.raises(ValueError):
        verify_webhook(old_body, old, WHSEC)
    with pytest.raises(ValueError):
        verify_webhook(body, "v1=abc", WHSEC)


def test_plans_parse_and_validate():
    assert [p.id for p in parse_plans(PLANS)] == ["y1", "m6"]
    with pytest.raises(ValueError):
        parse_plans('[{"id":"x","label":"x","days":0,"amount":100,"currency":"usd"}]')


def test_closed_until_configured_and_live_needs_commercial_plan():
    assert Payments(PaySettings()).closed_reason() == "not_configured"
    assert Payments(settings(webhook_secret="")).closed_reason() == "not_configured"
    assert Payments(settings(), stripe=FakeStripe()).closed_reason() is None
    live = settings(stripe_key="sk_live_abc")
    assert Payments(live, stripe=FakeStripe()).closed_reason() == "commercial_plan_pending"
    live_ok = settings(stripe_key="sk_live_abc", commercial_confirmed=True)
    assert Payments(live_ok, stripe=FakeStripe()).closed_reason() is None


def test_private_key_with_escaped_newlines():
    p = Payments(settings(private_key_pem=PEM.decode().replace("\n", "\\n")), stripe=FakeStripe())
    assert p.key is not None


# ------------------------------------------------------------------ API


def test_plans_endpoint(shop):
    client, _, _ = shop
    r = client.get("/buy/plans").json()
    assert r["open"] is True
    assert [p["id"] for p in r["plans"]] == ["y1", "m6"]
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
    client, stripe, st = shop
    r = client.post("/buy", json={"plan": "y1", "name": "  Al Noor Solar "})
    assert r.status_code == 201
    b = r.json()
    assert b["url"].startswith("https://checkout.stripe.com/")
    order = st.orders[b["order"]]
    # Only a hash of the token is stored; the name is not sent to Stripe.
    assert order["token_sha256"] != b["token"] and len(order["token_sha256"]) == 64
    assert "Al Noor" not in json.dumps(stripe.sessions)

    status = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert status == {"status": "pending"}

    body, header = signed(completed(stripe.sessions[order["stripe_session"]]))
    assert client.post("/stripe/webhook", content=body, headers={"stripe-signature": header}).status_code == 200

    paid = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert paid["status"] == "paid"
    claims = check_code(paid["code"])
    assert claims["name"] == "Al Noor Solar"
    assert (date.fromisoformat(claims["exp"]) - date.today()).days == 365
    assert paid["expires"] == claims["exp"]

    # A repeated webhook keeps the first code.
    client.post("/stripe/webhook", content=body, headers={"stripe-signature": header})
    again = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert again["code"] == paid["code"]


def test_missed_webhook_poll_asks_stripe(shop):
    client, stripe, st = shop
    b = client.post("/buy", json={"plan": "m6", "name": "Sun Co"}).json()
    sid = st.orders[b["order"]]["stripe_session"]
    stripe.sessions[sid]["payment_status"] = "paid"
    r = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert r["status"] == "paid"
    assert check_code(r["code"])["name"] == "Sun Co"


def test_stripe_down_on_poll_stays_pending(shop):
    client, stripe, _ = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    stripe.fail = True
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
    client, stripe, st = shop
    b = client.post("/buy", json={"plan": "y1", "name": "A"}).json()
    session = stripe.sessions[st.orders[b["order"]]["stripe_session"]]
    body, header = signed(completed(session), secret="whsec_forged")
    assert client.post("/stripe/webhook", content=body, headers={"stripe-signature": header}).status_code == 400
    unpaid = {"type": "checkout.session.completed", "data": {"object": {**session, "payment_status": "unpaid"}}}
    body, header = signed(unpaid)
    assert client.post("/stripe/webhook", content=body, headers={"stripe-signature": header}).status_code == 200
    # A session that is not this order's (e.g. another shop's event) is ignored.
    other = completed({**session, "id": "cs_other"})
    body, header = signed(other)
    client.post("/stripe/webhook", content=body, headers={"stripe-signature": header})
    assert st.orders[b["order"]]["code"] is None


# ------------------------------------------------------------- Postgres


def test_orders_table_round_trip(store: Store):
    with store.connect() as c:
        c.execute("DROP TABLE IF EXISTS orders")
    store.create_tables()
    stripe = FakeStripe()
    s = Settings(database_url=URL, data_dir=DATA, pay=settings())
    with TestClient(create_app(s, store, Payments(s.pay, stripe=stripe))) as client:
        b = client.post("/buy", json={"plan": "y1", "name": "Al Noor Solar"}).json()
        stripe.sessions[store.order(b["order"])["stripe_session"]]["payment_status"] = "paid"
        r = client.get(f"/buy/{b['order']}", headers={"x-order-token": b["token"]}).json()
    assert check_code(r["code"])["name"] == "Al Noor Solar"
    cols = {
        r["column_name"]
        for r in store.connect()
        .execute("SELECT column_name FROM information_schema.columns WHERE table_name = 'orders'")
        .fetchall()
    }
    assert not any("ip" == c or "addr" in c or "agent" in c for c in cols)
