"""Settings from environment variables. No secrets live in the repo."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class PaySettings:
    """Card payment for installer codes (Stripe Checkout). All optional: when
    unset, /buy reports "closed" and the app offers Bankak/bank transfer only.

    STRIPE_SECRET_KEY            sk_test_… or sk_live_…
    STRIPE_WEBHOOK_SECRET        whsec_… (Stripe dashboard → Webhooks)
    SHAMS_INSTALLER_PRIVATE_KEY  the installer.pem contents (PEM text)
    SHAMS_PLANS                  JSON list, e.g.
                                 [{"id":"y1","label":"1 year","days":365,"amount":2500,"currency":"usd"}]
                                 (amount in the currency's smallest unit: 2500 = 25.00 USD)
    SHAMS_SITE_URL               where the "payment done" page lives (GitHub Pages)
    OPENMETEO_COMMERCIAL_CONFIRMED  "yes" once the Open-Meteo commercial plan is active.
                                 Live (sk_live_) payments stay closed until then
                                 (CLAUDE.md: switch before the first paid code).
    """

    stripe_key: str = ""
    webhook_secret: str = ""
    private_key_pem: str = ""
    plans_json: str = ""
    site_url: str = "https://mahmoudhusham.github.io/shams"
    commercial_confirmed: bool = False

    @staticmethod
    def from_env() -> PaySettings:
        e = os.environ
        return PaySettings(
            stripe_key=e.get("STRIPE_SECRET_KEY", "").strip(),
            webhook_secret=e.get("STRIPE_WEBHOOK_SECRET", "").strip(),
            private_key_pem=e.get("SHAMS_INSTALLER_PRIVATE_KEY", "").strip(),
            plans_json=e.get("SHAMS_PLANS", "").strip(),
            site_url=e.get("SHAMS_SITE_URL", "").strip().rstrip("/") or PaySettings.site_url,
            commercial_confirmed=e.get("OPENMETEO_COMMERCIAL_CONFIRMED", "").strip().lower() in ("yes", "true", "1"),
        )


@dataclass(frozen=True)
class Settings:
    database_url: str
    data_dir: Path
    pay: PaySettings = field(default_factory=PaySettings)

    @staticmethod
    def from_env() -> Settings:
        url = os.environ.get("DATABASE_URL", "").strip()
        if not url:
            raise RuntimeError("DATABASE_URL is not set (Neon Postgres connection string)")
        return Settings(
            database_url=url,
            data_dir=Path(os.environ.get("SHAMS_DATA", _ROOT / "data")),
            pay=PaySettings.from_env(),
        )
