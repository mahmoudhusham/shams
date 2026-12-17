"""Card payment for installer codes, through Stripe Checkout (hosted page).

Flow (direct build only; the family app never calls these endpoints):
1. App → POST /buy {plan, name}. We create an order and a Stripe Checkout
   Session, and return the payment page URL plus a secret order token.
2. The installer pays on Stripe's page (card details never touch Shams).
3. Stripe → POST /stripe/webhook (signed). We sign an activation code with the
   installer private key and keep it on the order.
4. App polls GET /buy/{order} with the token and activates itself. If the
   webhook was missed, the poll asks Stripe directly, so a paid order always
   gets its code.

Only what the code needs is stored: plan, price, the name to print on the
installer's reports, the Stripe session ID, and the code. No IP address, no
card data, nothing about families. The installer name is not sent to Stripe.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
import time
from dataclasses import dataclass
from datetime import date, timedelta

import httpx
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from .config import PaySettings

CODE_PREFIX = "SHI1"
STRIPE_API = "https://api.stripe.com/v1"
WEBHOOK_TOLERANCE_S = 300


@dataclass(frozen=True)
class Plan:
    id: str
    label: str
    days: int
    amount: int  # smallest currency unit (cents)
    currency: str

    def public(self) -> dict:
        return {"id": self.id, "label": self.label, "days": self.days, "amount": self.amount, "currency": self.currency}


def parse_plans(raw: str) -> list[Plan]:
    if not raw:
        return []
    out = []
    for p in json.loads(raw):
        plan = Plan(
            id=str(p["id"]),
            label=str(p["label"]),
            days=int(p["days"]),
            amount=int(p["amount"]),
            currency=str(p["currency"]).lower(),
        )
        if not (1 <= plan.days <= 3660 and plan.amount > 0 and len(plan.currency) == 3):
            raise ValueError(f"bad plan {p}")
        out.append(plan)
    return out


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).decode().rstrip("=")


def sign_code(key: Ed25519PrivateKey, name: str, expires: date, installer_id: str | None = None) -> str:
    """Same format as scripts/issue_code.py and the app's verifier."""
    payload = json.dumps(
        {"id": installer_id or secrets.token_hex(8), "name": name, "exp": expires.isoformat()},
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    return f"{CODE_PREFIX}.{b64(payload)}.{b64(key.sign(payload))}"


def load_private_key(pem: str) -> Ed25519PrivateKey:
    # Render env vars may hold the PEM with literal "\n".
    k = serialization.load_pem_private_key(pem.replace("\\n", "\n").encode(), password=None)
    if not isinstance(k, Ed25519PrivateKey):
        raise ValueError("SHAMS_INSTALLER_PRIVATE_KEY is not an Ed25519 key")
    return k


def verify_webhook(body: bytes, header: str, secret: str, now: float | None = None) -> dict:
    """Stripe-Signature: t=<unix>,v1=<hex hmac-sha256 of "t.body">."""
    parts: dict[str, list[str]] = {}
    for item in header.split(","):
        k, _, v = item.strip().partition("=")
        parts.setdefault(k, []).append(v)
    try:
        t = int(parts["t"][0])
    except (KeyError, ValueError) as e:
        raise ValueError("no timestamp") from e
    if abs((now or time.time()) - t) > WEBHOOK_TOLERANCE_S:
        raise ValueError("timestamp outside tolerance")
    expected = hmac.new(secret.encode(), f"{t}.".encode() + body, hashlib.sha256).hexdigest()
    if not any(hmac.compare_digest(expected, v) for v in parts.get("v1", [])):
        raise ValueError("signature does not match")
    return json.loads(body)


class Stripe:
    """The two Stripe calls Shams needs, over plain HTTPS (no SDK)."""

    def __init__(self, key: str, client: httpx.Client | None = None):
        self.key = key
        self.client = client or httpx.Client(timeout=20)

    def create_session(self, order_id: str, plan: Plan, site_url: str) -> dict:
        r = self.client.post(
            f"{STRIPE_API}/checkout/sessions",
            auth=(self.key, ""),
            headers={"Idempotency-Key": f"shams-order-{order_id}"},
            data={
                "mode": "payment",
                "client_reference_id": order_id,
                "metadata[order]": order_id,
                "line_items[0][quantity]": "1",
                "line_items[0][price_data][currency]": plan.currency,
                "line_items[0][price_data][unit_amount]": str(plan.amount),
                "line_items[0][price_data][product_data][name]": f"Shams installer mode: {plan.label}",
                "success_url": f"{site_url}/paid.html",
                "cancel_url": f"{site_url}/paid.html?cancelled=1",
            },
        )
        r.raise_for_status()
        return r.json()

    def get_session(self, session_id: str) -> dict:
        r = self.client.get(f"{STRIPE_API}/checkout/sessions/{session_id}", auth=(self.key, ""))
        r.raise_for_status()
        return r.json()


class Payments:
    def __init__(self, s: PaySettings, stripe: Stripe | None = None):
        self.s = s
        self.plans = parse_plans(s.plans_json)
        self.key = load_private_key(s.private_key_pem) if s.private_key_pem else None
        self.stripe = stripe or (Stripe(s.stripe_key) if s.stripe_key else None)

    @property
    def live(self) -> bool:
        return self.s.stripe_key.startswith(("sk_live_", "rk_live_"))

    def closed_reason(self) -> str | None:
        if not (self.stripe and self.key and self.plans and self.s.webhook_secret):
            return "not_configured"
        if self.live and not self.s.commercial_confirmed:
            # CLAUDE.md: switch to an Open-Meteo commercial plan before the first paid code.
            return "commercial_plan_pending"
        return None

    def plan(self, plan_id: str) -> Plan | None:
        return next((p for p in self.plans if p.id == plan_id), None)

    def code_for(self, name: str, plan: Plan, today: date) -> tuple[str, date]:
        assert self.key is not None
        expires = today + timedelta(days=plan.days)
        return sign_code(self.key, name, expires), expires


def new_order_id() -> str:
    return secrets.token_hex(12)


def new_token() -> str:
    return secrets.token_urlsafe(24)


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()
