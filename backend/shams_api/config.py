"""Settings from environment variables. No secrets live in the repo."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class PaySettings:
    """Card payment for installer codes (Polar, polar.sh). All optional: when
    unset, /buy reports "closed" and the app offers Bankak/bank transfer only.

    POLAR_ACCESS_TOKEN           organization access token (scopes checkouts:read, checkouts:write)
    POLAR_SERVER                 "sandbox" (test) or "production" (real money; default sandbox)
    POLAR_WEBHOOK_SECRET         the endpoint secret (whsec_…) from Polar → Settings → Webhooks
    SHAMS_INSTALLER_PRIVATE_KEY  the installer.pem contents (PEM text)
    SHAMS_PLANS                  JSON list, one entry per Polar product, e.g.
                                 [{"id":"y1","label":"1 year","days":365,"amount":2500,"currency":"usd",
                                   "product":"<Polar product ID>"}]
                                 (amount in cents, shown in the app; keep it equal to the Polar price)
    SHAMS_SITE_URL               where the "payment done" page lives (GitHub Pages)
    OPENMETEO_COMMERCIAL_CONFIRMED  "yes" once the Open-Meteo commercial plan is active.
                                 Production payments stay closed until then
                                 (CLAUDE.md: switch before the first paid code).
    """

    polar_token: str = ""
    polar_server: str = "sandbox"
    webhook_secret: str = ""
    private_key_pem: str = ""
    plans_json: str = ""
    site_url: str = "https://mahmoudhusham.github.io/shams"
    commercial_confirmed: bool = False

    @staticmethod
    def from_env() -> PaySettings:
        e = os.environ
        server = e.get("POLAR_SERVER", "sandbox").strip().lower()
        return PaySettings(
            polar_token=e.get("POLAR_ACCESS_TOKEN", "").strip(),
            polar_server="production" if server == "production" else "sandbox",
            webhook_secret=e.get("POLAR_WEBHOOK_SECRET", "").strip(),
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
