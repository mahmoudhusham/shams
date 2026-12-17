from datetime import date

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

import issue_code as ic


def test_issue_and_verify(tmp_path):
    pub = ic.gen_key(tmp_path / "k.pem")
    key = ic.load_key(tmp_path / "k.pem")
    code = ic.issue(key, "Al Noor Solar", date(2027, 12, 31))
    got = ic.verify(code, pub)
    assert got["name"] == "Al Noor Solar" and got["exp"] == "2027-12-31"
    assert len(got["id"]) == 16


def test_one_changed_character_is_rejected(tmp_path):
    pub = ic.gen_key(tmp_path / "k.pem")
    code = ic.issue(ic.load_key(tmp_path / "k.pem"), "Al Noor Solar", date(2027, 12, 31))
    for i in (6, len(code) // 2, len(code) - 3):
        bad = code[:i] + ("A" if code[i] != "A" else "B") + code[i + 1 :]
        with pytest.raises(Exception):  # noqa: B017 - any failure is a rejection
            ic.verify(bad, pub)


def test_other_key_is_rejected(tmp_path):
    pub = ic.gen_key(tmp_path / "k.pem")
    other = Ed25519PrivateKey.generate()
    with pytest.raises(ValueError):
        ic.verify(ic.issue(other, "X", date(2027, 1, 1)), pub)


def test_private_key_never_inside_the_repo():
    with pytest.raises(SystemExit):
        ic.gen_key(ic.REPO / "scripts" / "installer.pem")


def test_name_and_arabic():
    k = Ed25519PrivateKey.generate()
    code = ic.issue(k, "طاقة النور", date(2027, 1, 1))
    assert ic.verify(code, ic.public_key_b64(k))["name"] == "طاقة النور"
    with pytest.raises(ValueError):
        ic.issue(k, " ", date(2027, 1, 1))


def _run(*args):
    import subprocess
    import sys
    from pathlib import Path

    script = Path(__file__).resolve().parents[1] / "issue_code.py"
    return subprocess.run([sys.executable, str(script), *args], capture_output=True, text=True, encoding="utf-8")


def test_paid_code_needs_commercial_plan_and_logs_sale(tmp_path):
    ic.gen_key(tmp_path / "k.pem")
    base = ["issue", "--key", str(tmp_path / "k.pem"), "--name", "Al Noor Solar", "--days", "365"]
    r = _run(*base, "--paid")
    assert r.returncode != 0 and "commercial plan" in r.stderr
    ledger = tmp_path / "sales.csv"
    r = _run(*base, "--paid", "--commercial-plan-confirmed", "--amount", "60000 SDG", "--ledger", str(ledger))
    assert r.returncode == 0, r.stderr
    code = r.stdout.strip().splitlines()[-1]
    assert code.startswith("SHI1.") and "Al Noor Solar" in r.stdout
    rows = ledger.read_text(encoding="utf-8").splitlines()
    assert rows[0].startswith("issued,installer_id,name") and "60000 SDG" in rows[1]


def test_free_code_and_ledger_outside_repo(tmp_path):
    ic.gen_key(tmp_path / "k.pem")
    r = _run("issue", "--key", str(tmp_path / "k.pem"), "--name", "Test", "--days", "7", "--free")
    assert r.returncode == 0
    r = _run(
        "issue",
        "--key",
        str(tmp_path / "k.pem"),
        "--name",
        "T",
        "--days",
        "7",
        "--free",
        "--ledger",
        str(ic.REPO / "sales.csv"),
    )
    assert r.returncode != 0 and not (ic.REPO / "sales.csv").exists()
