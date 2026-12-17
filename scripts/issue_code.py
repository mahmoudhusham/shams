"""Installer activation codes (Ed25519), checked offline by the `direct` app.

Payment happens outside the app. The private key lives OUTSIDE the
repository (never commit it); the app embeds only the public key.

One-time, on your own computer:

    python scripts/issue_code.py gen-key --out C:/Users/you/shams-keys/installer.pem

It prints the public key. Set it as the GitHub Actions variable
SHAMS_INSTALLER_PUBKEY (CI passes it to the direct build). Back the .pem up.

For each paying installer:

    python scripts/issue_code.py issue --key C:/Users/you/shams-keys/installer.pem --name "Al Noor Solar" --days 365 \
        --paid --amount "60,000 SDG" --reference "Bankak 123456" --ledger C:/Users/you/shams-keys/sales.csv

It prints a WhatsApp-ready reply with the code. --paid refuses to run until
the Open-Meteo commercial plan is confirmed (CLAUDE.md: switch before the
first paid code): pass --commercial-plan-confirmed once OPENMETEO_API_KEY is
set in GitHub. Use --free for test or gift codes. The ledger (optional, kept
outside the repo) is a CSV for your own bookkeeping.

Code format: SHI1.<base64url payload>.<base64url signature>, where payload =
{"id": random installer ID, "name": name printed on reports, "exp": YYYY-MM-DD}.
"""

from __future__ import annotations

import argparse
import base64
import csv
import json
import secrets
import sys
from datetime import date, timedelta
from pathlib import Path

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

PREFIX = "SHI1"
REPO = Path(__file__).resolve().parents[1]


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).decode().rstrip("=")


def unb64(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def _outside_repo(p: Path) -> None:
    p = p.resolve()
    if p == REPO or REPO in p.parents:
        raise SystemExit(f"refusing to keep a private key inside the repository: {p}")


def gen_key(out: Path) -> str:
    _outside_repo(out)
    if out.exists():
        raise SystemExit(f"{out} already exists; not overwriting a private key")
    key = Ed25519PrivateKey.generate()
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(
        key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    )
    return public_key_b64(key)


def public_key_b64(key: Ed25519PrivateKey) -> str:
    return b64(key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))


def load_key(path: Path) -> Ed25519PrivateKey:
    k = serialization.load_pem_private_key(path.read_bytes(), password=None)
    if not isinstance(k, Ed25519PrivateKey):
        raise SystemExit("not an Ed25519 key")
    return k


def issue(key: Ed25519PrivateKey, name: str, expires: date, installer_id: str | None = None) -> str:
    name = name.strip()
    if not name or len(name) > 60:
        raise ValueError("name must be 1-60 characters")
    payload = json.dumps(
        {"id": installer_id or secrets.token_hex(8), "name": name, "exp": expires.isoformat()},
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    return f"{PREFIX}.{b64(payload)}.{b64(key.sign(payload))}"


def verify(code: str, public_b64: str) -> dict:
    """Same check as the app (for tests and support)."""
    prefix, p, s = code.strip().split(".")
    if prefix != PREFIX:
        raise ValueError("unknown code version")
    payload = unb64(p)
    try:
        Ed25519PublicKey.from_public_bytes(unb64(public_b64)).verify(unb64(s), payload)
    except InvalidSignature as e:
        raise ValueError("signature does not match") from e
    return json.loads(payload)


def reply(code: str, name: str, expires: date) -> str:
    """WhatsApp-ready message (Arabic + English) to send back to the installer."""
    return (
        f"شكراً! ده كود وضع الفني في شمس، باسم {name}، صالح لحدي {expires.isoformat()}.\n"
        "افتح شمس ← وضع الفني ← الصق الكود. بيشتغل بدون نت.\n\n"
        f"Thank you! Your Shams installer code for {name}, valid until {expires.isoformat()}.\n"
        "Open Shams → Installer mode → paste the code. It works offline.\n\n"
        f"{code}"
    )


def log_sale(ledger: Path, row: dict) -> None:
    _outside_repo(ledger)
    new = not ledger.exists()
    ledger.parent.mkdir(parents=True, exist_ok=True)
    with ledger.open("a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(row))
        if new:
            w.writeheader()
        w.writerow(row)


def main() -> int:
    # Windows consoles default to a legacy code page; the reply has Arabic.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("gen-key")
    g.add_argument("--out", type=Path, required=True)
    i = sub.add_parser("issue")
    i.add_argument("--key", type=Path, required=True)
    i.add_argument("--name", required=True)
    grp = i.add_mutually_exclusive_group(required=True)
    grp.add_argument("--days", type=int)
    grp.add_argument("--expires", type=date.fromisoformat)
    kind = i.add_mutually_exclusive_group(required=True)
    kind.add_argument("--paid", action="store_true", help="a code someone paid for")
    kind.add_argument("--free", action="store_true", help="test or gift code")
    i.add_argument("--commercial-plan-confirmed", action="store_true")
    i.add_argument("--amount", default="")
    i.add_argument("--reference", default="", help="payment reference (bank transfer number)")
    i.add_argument("--ledger", type=Path, help="CSV sales log, outside the repository")
    a = ap.parse_args()
    if a.cmd == "gen-key":
        print(f"private key written to {a.out} (keep it safe, never commit it)")
        print(f"public key (GitHub variable SHAMS_INSTALLER_PUBKEY): {gen_key(a.out)}")
    else:
        if a.paid and not a.commercial_plan_confirmed:
            raise SystemExit(
                "Paid codes need an Open-Meteo commercial plan first (OPENMETEO_API_KEY in GitHub). "
                "Then add --commercial-plan-confirmed. For test or gift codes use --free."
            )
        exp = a.expires or date.today() + timedelta(days=a.days)
        code = issue(load_key(a.key), a.name, exp)
        if a.ledger:
            payload = json.loads(unb64(code.split(".")[1]))
            log_sale(
                a.ledger,
                {
                    "issued": date.today().isoformat(),
                    "installer_id": payload["id"],
                    "name": a.name,
                    "expires": exp.isoformat(),
                    "paid": "yes" if a.paid else "no",
                    "amount": a.amount,
                    "reference": a.reference,
                },
            )
        print(reply(code, a.name, exp))
    return 0


if __name__ == "__main__":
    sys.exit(main())
