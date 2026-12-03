from __future__ import annotations

from shams_api import ATTRIBUTION
from shams_api.areas import load_areas, tilt_azimuth
from shams_api.main import interpolate_now
from shams_api.refresh import refresh

from .conftest import Recorder


def test_health_reports_cache_and_budget(api):
    r = api.get("/health")
    assert r.status_code == 200
    j = r.json()
    assert j["status"] == "ok"
    assert j["areas"] >= 30
    assert j["forecasts_cached"] == 0
    assert j["call_budget"] == 9000


def test_forecast_before_first_refresh_is_503_so_app_falls_back(api):
    r = api.get("/forecast", params={"area": "omdurman", "facing": "south"})
    assert r.status_code == 503


def test_unknown_area_and_bad_facing(api):
    assert api.get("/forecast", params={"area": "atlantis"}).status_code == 404
    assert api.get("/forecast", params={"area": "omdurman", "facing": "north"}).status_code == 422


def test_refresh_then_forecast_shape_matches_app(api, settings, store, om, recorder: Recorder):
    ok, failed = refresh(settings, store, om, only=["omdurman"], pause_s=0)
    assert (ok, failed) == (4, 0)
    # 1 air-quality + 4 facings
    assert len(recorder.calls) == 5
    r = api.get("/forecast", params={"area": "omdurman", "facing": "south"})
    assert r.status_code == 200
    j = r.json()
    assert j["attribution"] == ATTRIBUTION
    assert j["area"] == "omdurman" and j["facing"] == "south"
    assert j["fetched_at"].endswith("Z")
    assert j["dust_checked"] is True
    h = j["hours"][12]
    assert set(h) == {"time", "gti", "temp", "aod", "dust", "precip", "gust"}
    assert h["aod"] == 0.5 and h["dust"] == 60.0
    assert set(j["daily"][0]) == {"date", "sunrise", "sunset"}
    assert r.headers["cache-control"].startswith("public")
    assert api.get("/health").json()["forecasts_cached"] == 4


def test_forecast_request_uses_tilt_latitude_and_azimuth(settings, store, om, recorder):
    refresh(settings, store, om, only=["omdurman"], pause_s=0)
    fc = [c for c in recorder.calls if "air-quality" not in c.url.host]
    by_az = {c.url.params["azimuth"]: c.url.params for c in fc}
    assert set(by_az) == {"0.0", "-90.0", "90.0"}  # south (and flat), east, west
    south = next(c.url.params for c in fc if c.url.params["tilt"] != "0.0" and c.url.params["azimuth"] == "0.0")
    assert south["tilt"] == "16.0"  # Omdurman 15.6° N
    assert south["timezone"] == "Africa/Khartoum"
    assert "global_tilted_irradiance" in south["hourly"]
    assert "wind_gusts_10m" in south["hourly"]
    air = next(c for c in recorder.calls if "air-quality" in c.url.host)
    assert air.url.params["hourly"] == "aerosol_optical_depth,dust"


def test_air_quality_down_keeps_forecast_but_marks_dust_unchecked(settings, store, om, recorder):
    recorder.fail.add("air")
    ok, _ = refresh(settings, store, om, only=["omdurman"], pause_s=0)
    assert ok == 4
    f = store.get_forecast("omdurman", "east")
    assert f["dust_checked"] is False
    assert all(h["aod"] is None for h in f["hours"])


def test_failed_refresh_keeps_last_cache(settings, store, om, recorder):
    refresh(settings, store, om, only=["omdurman"], pause_s=0)
    before = store.get_forecast("omdurman", "south")
    recorder.fail.add("forecast")
    ok, failed = refresh(settings, store, om, only=["omdurman"], pause_s=0)
    assert (ok, failed) == (0, 4)
    assert store.get_forecast("omdurman", "south") == before


def test_daily_call_budget_is_never_exceeded(settings, store, recorder):
    import httpx

    from shams_api.config import Settings
    from shams_api.openmeteo import OpenMeteo

    tight = Settings(data_dir=settings.data_dir, db_path=settings.db_path, daily_call_budget=7)
    om = OpenMeteo(tight, store, httpx.Client(transport=httpx.MockTransport(recorder)))
    refresh(tight, store, om, pause_s=0)
    assert store.calls_today() == 7
    assert len(recorder.calls) == 7


def test_full_refresh_stays_far_below_open_meteo_limit(settings):
    areas = len(load_areas(settings.data_dir))
    per_run = areas * 5
    assert per_run * 8 < 10_000 / 2  # every 3 h, with plenty of headroom


def test_now_live_then_cached(api, recorder):
    r = api.get("/now", params={"area": "omdurman", "facing": "south"})
    assert r.status_code == 200
    j = r.json()
    assert j["source"] == "live" and j["gti"] == 870.0 and j["temp"] == 31.5
    assert j["attribution"] == ATTRIBUTION
    n = len(recorder.calls)
    assert api.get("/now", params={"area": "omdurman", "facing": "south"}).json() == j
    assert len(recorder.calls) == n  # served from the 15-minute cache


def test_now_falls_back_to_forecast(api, settings, store, om, recorder):
    refresh(settings, store, om, only=["omdurman"], pause_s=0)
    recorder.fail.add("current")
    j = api.get("/now", params={"area": "omdurman", "facing": "west"}).json()
    assert j["source"] == "forecast"
    assert j["gti"] >= 0 and j["temp"] > 20


def test_now_with_nothing_is_503(api, recorder):
    recorder.fail.add("current")
    assert api.get("/now", params={"area": "omdurman"}).status_code == 503


def test_interpolate_now_midpoint():
    from datetime import datetime

    f = {
        "hours": [
            {"time": "2026-12-03T12:00", "gti": 800, "temp": 30},
            {"time": "2026-12-03T13:00", "gti": 600, "temp": 32},
        ]
    }
    out = interpolate_now(f, datetime(2026, 12, 3, 12, 30))
    assert out == {"time": "2026-12-03T12:30:00", "gti": 700.0, "temp": 31.0}
    assert interpolate_now(f, datetime(2026, 12, 4)) is None


def test_climatology_and_areas(api):
    c = api.get("/climatology", params={"area": "omdurman"}).json()
    assert len(c["months"]) == 12
    assert {"ghi_kwh_m2_day", "t2m_c", "t2m_min_c"} <= set(c["months"][0])
    ids = {a["id"] for a in api.get("/areas").json()}
    assert "omdurman" in ids and "khartoum" in ids


def test_flat_and_facing_geometry():

    from shams_api.areas import Area

    a = Area("x", "X", 19.6, 37.2)
    assert tilt_azimuth(a, "flat") == (0.0, 0.0)
    assert tilt_azimuth(a, "south") == (20.0, 0.0)
    assert tilt_azimuth(a, "east") == (20.0, -90.0)
    assert tilt_azimuth(a, "west") == (20.0, 90.0)
