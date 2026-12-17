"""Card payment for installer codes, through Polar (polar.sh), a merchant of
record: Polar takes the card on its own hosted checkout page, handles tax
worldwide and pays the seller out (Turkey included), so no website approval
or local payment company is needed.

Flow (direct build only; the family app never calls these endpoints):
1. App → POST /buy {plan, name}. We create an order and a Polar checkout
   session, and return the checkout URL plus a secret order token.
2. The installer pays on Polar's page (card details never touch Shams).
3. Polar → POST /payments/webhook (`order.paid`, signed). We sign an
   activation code with the installer private key and keep it on the order.
4. App polls GET /buy/{order} with the token and activates itself. If the
   webhook was missed, the poll asks Polar directly, so a paid order always
   gets its code.

Only what the code needs is stored: plan, price, the name to print on the
installer's reports, the Polar checkout ID, and the code. No IP address, no
card data, nothing about families. The installer name is not sent to Polar.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import json
import logging
import secrets
import time
from dataclasses import dataclass
from datetime import date, timedelta

import httpx
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from .config import PaySettings

log = logging.getLogger("shams.payments")

CODE_PREFIX = "SHI1"
POLAR_API = {"production": "https://api.polar.sh", "sandbox": "https://sandbox-api.polar.sh"}
POLAR_VERSION = "2026-10"
WEBHOOK_TOLERANCE_S = 300


@dataclass(frozen=True)
class Plan:
    id: str
    label: str
    days: int
    amount: int  # smallest currency unit (cents); shown in the app, must match the Polar product
    currency: str
    product: str = ""  # Polar product ID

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
            product=str(p.get("product", "")),
        )
        if not (1 <= plan.days <= 3660 and plan.amount > 0 and len(plan.currency) == 3 and plan.product):
            raise ValueError(f"bad plan {p}: needs days 1-3660, amount > 0, 3-letter currency, Polar product ID")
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


def webhook_keys(secret: str) -> list[bytes]:
    """Standard Webhooks: `whsec_` + base64 key. Polar endpoints made before
    September 2026 used the UTF-8 bytes of the whole string; accept both."""
    keys = []
    if secret.startswith("whsec_"):
        try:
            keys.append(base64.b64decode(secret[len("whsec_") :], validate=True))
        except binascii.Error:
            pass
    keys.append(secret.encode())
    return keys


def sign_webhook(key: bytes, msg_id: str, timestamp: str, body: bytes) -> str:
    mac = hmac.new(key, f"{msg_id}.{timestamp}.".encode() + body, hashlib.sha256).digest()
    return "v1," + base64.b64encode(mac).decode()


def verify_webhook(body: bytes, headers: dict[str, str], secret: str, now: float | None = None) -> dict:
    """Standard Webhooks signature: webhook-id, webhook-timestamp,
    webhook-signature = space-separated "v1,<base64 hmac-sha256>"."""
    msg_id = headers.get("webhook-id", "")
    ts = headers.get("webhook-timestamp", "")
    sigs = headers.get("webhook-signature", "").split()
    if not (msg_id and ts and sigs and secret):
        raise ValueError("missing webhook headers")
    try:
        t = int(ts)
    except ValueError as e:
        raise ValueError("bad timestamp") from e
    if abs((now or time.time()) - t) > WEBHOOK_TOLERANCE_S:
        raise ValueError("timestamp outside tolerance")
    for key in webhook_keys(secret):
        expected = sign_webhook(key, msg_id, ts, body)
        if any(hmac.compare_digest(expected, s) for s in sigs):
            return json.loads(body)
    raise ValueError("signature does not match")


class Polar:
    """The two Polar calls Shams needs, over plain HTTPS (no SDK)."""

    def __init__(self, token: str, server: str = "production", client: httpx.Client | None = None):
        self.token = token
        self.base = POLAR_API[server]
        self.client = client or httpx.Client(timeout=20)

    def _headers(self) -> dict:
        return {"Authorization": f"Bearer {self.token}", "Polar-Version": POLAR_VERSION}

    def create_checkout(self, order_id: str, plan: Plan, site_url: str) -> dict:
        r = self.client.post(
            f"{self.base}/v1/checkouts/",
            headers=self._headers(),
            json={
                "products": [plan.product],
                "metadata": {"shams_order": order_id},
                "success_url": f"{site_url}/paid.html",
                "allow_discount_codes": False,
            },
        )
        r.raise_for_status()
        j = r.json()
        return {"id": j["id"], "url": j["url"]}

    def checkout_paid(self, checkout_id: str) -> bool:
        r = self.client.get(f"{self.base}/v1/checkouts/{checkout_id}", headers=self._headers())
        r.raise_for_status()
        return r.json().get("status") == "succeeded"


def paid_checkout_id(event: dict) -> str | None:
    """The checkout ID of a paid order/checkout event, else None."""
    data = event.get("data") or {}
    if event.get("type") == "order.paid" and (data.get("paid", True) and data.get("status", "paid") == "paid"):
        return data.get("checkout_id")
    if event.get("type") == "checkout.updated" and data.get("status") == "succeeded":
        return data.get("id")
    return None


class Payments:
    def __init__(self, s: PaySettings, provider: Polar | None = None):
        self.s = s
        self.plans: list[Plan] = []
        self.key: Ed25519PrivateKey | None = None
        # A bad payment setting closes card payment only; /health and
        # /contribute must keep working.
        self.config_error: str | None = None
        try:
            self.plans = parse_plans(s.plans_json)
        except (ValueError, KeyError, TypeError) as e:
            self.config_error = f"SHAMS_PLANS: {e}"
        try:
            self.key = load_private_key(s.private_key_pem) if s.private_key_pem else None
        except (ValueError, TypeError):
            self.config_error = self.config_error or "SHAMS_INSTALLER_PRIVATE_KEY is not a valid Ed25519 PEM key"
        if self.config_error:
            log.error("card payment closed: %s", self.config_error)
        self.provider = provider or (Polar(s.polar_token, s.polar_server) if s.polar_token else None)

    @property
    def live(self) -> bool:
        return self.s.polar_server == "production"

    def closed_reason(self) -> str | None:
        if self.config_error:
            return "config_error"
        if not (self.provider and self.key and self.plans and self.s.webhook_secret):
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
