import json
import logging
from datetime import UTC, datetime, timedelta
from pathlib import Path

from shams_api.config import Settings
from shams_api.db import Store
from shams_api.main import create_app
from shams_api.schema import Contribution, allowlist
from tests.conftest import DATA, URL, payload

ROOT = Path(__file__).resolve().parents[2]


def test_health_200_with_database(api):
    r = api.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok", "database": True}


def test_health_503_without_database():
    from fastapi.testclient import TestClient

    bad = Store("postgresql://nobody:x@127.0.0.1:1/none")
    app = create_app(Settings(database_url=URL, data_dir=DATA), bad)
    r = TestClient(app).get("/health")  # no `with`: lifespan (create tables) does not run
    assert r.status_code == 503


def test_contribute_round_trip_lands_in_postgres(api, store):
    r = api.post("/contribute", json=payload())
    assert r.status_code == 201, r.text
    assert r.json() == {"status": "counted"}
    row = store.rows()[0]
    assert (row["city"], row["capacity_ratio"], row["label_wh"]) == ("Omdurman", 0.55, 5000)
    assert row["safety_warnings"] == {"overVoltage": True, "overload": False}


def test_optional_fields_may_be_left_out(api):
    r = api.post("/contribute", json=payload(system_kwp=None, sizing_status=None, safety_warnings=None))
    assert r.status_code == 201


def test_unknown_field_is_rejected(api, store):
    for extra in ({"brand": "X"}, {"phone": "0912"}, {"lat": 15.6}, {"seller": "y"}, {"exact_date": "2026-12-01"}):
        assert api.post("/contribute", json=payload(**extra)).status_code == 422
    assert store.rows() == []


def test_neighbourhood_names_are_rejected(api):
    assert api.post("/contribute", json=payload(city="Al Thawra")).status_code == 422
    assert api.post("/contribute", json=payload(city="Omdurman")).status_code == 201
    assert api.post("/contribute", json=payload(state="Kassala", city="Kassala")).status_code == 201


def test_rounding_is_enforced(api):
    assert api.post("/contribute", json=payload(label_wh=4800)).status_code == 422
    assert api.post("/contribute", json=payload(capacity_ratio=0.57)).status_code == 422
    assert api.post("/contribute", json=payload(system_kwp=2.2)).status_code == 422
    assert api.post("/contribute", json=payload(install_id="not-random")).status_code == 422


def test_schema_fields_equal_the_allowlist():
    al = allowlist(DATA)
    assert set(Contribution.model_fields) == set(al["required"]) | set(al["optional"])
    required = {k for k, f in Contribution.model_fields.items() if f.is_required()}
    assert required == set(al["required"])


def test_fourth_test_from_one_id_in_30_days_not_counted(store):
    p = Contribution.model_validate(payload())
    t0 = datetime(2026, 12, 1, tzinfo=UTC)
    got = [store.add(p, t0 + timedelta(days=i)) for i in range(4)]
    assert got == ["counted", "counted", "counted", "not_counted"]
    assert store.add(p, t0 + timedelta(days=31)) == "counted"  # the first left the window


def test_ratio_above_1_15_excluded(store):
    assert store.add(Contribution.model_validate(payload(capacity_ratio=1.3))) == "excluded"
    assert store.add(Contribution.model_validate(payload(capacity_ratio=1.15, install_id="1" * 32))) == "counted"


def test_identical_results_from_5_ids_same_city_week_held(store):
    t = datetime(2026, 12, 7, 10, tzinfo=UTC)  # a Monday
    got = [
        store.add(Contribution.model_validate(payload(install_id=f"{i:032x}")), t + timedelta(hours=i))
        for i in range(5)
    ]
    assert got == ["counted"] * 4 + ["held"]
    assert {r["status"] for r in store.rows()} == {"held"}
    # Another city the same week is unaffected.
    other = Contribution.model_validate(payload(install_id="f" * 32, state="Kassala", city="Kassala"))
    assert store.add(other, t) == "counted"


def test_no_ip_address_stored_or_logged(api, store, caplog):
    caplog.set_level(logging.DEBUG)
    r = api.post("/contribute", json=payload(), headers={"X-Forwarded-For": "203.0.113.7"})
    assert r.status_code == 201
    cols = set(store.columns())
    assert not cols & {"ip", "ip_address", "client", "client_host", "remote_addr", "user_agent", "headers"}
    row = json.dumps(store.rows(), default=str)
    assert "203.0.113.7" not in row and "testclient" not in row
    logs = "\n".join(rec.getMessage() for rec in caplog.records)
    assert "203.0.113.7" not in logs and "testclient" not in logs
    assert "0123456789abcdef" not in logs  # bodies are not logged either


def test_server_runs_without_access_log_or_proxy_headers():
    for f in ("backend/Dockerfile", "render.yaml"):
        text = (ROOT / f).read_text(encoding="utf-8")
        if "uvicorn" in text:
            assert "--no-access-log" in text, f
            assert "--proxy-headers" not in text, f


def test_privacy_page_lists_exactly_the_schema_fields():
    import re

    html = (ROOT / "docs" / "privacy.html").read_text(encoding="utf-8")
    listed = re.findall(r'data-field="([a-z_]+)"', html)
    assert len(listed) == len(set(listed))
    assert set(listed) == set(Contribution.model_fields)
