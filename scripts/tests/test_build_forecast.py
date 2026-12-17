"""Forecast workflow: a run produces a schema-valid file for every area in
areas.csv, generated_at within 15 minutes, using fewer than 300 calls, and
switches to the customer API when OPENMETEO_API_KEY is set."""

from datetime import UTC, datetime, timedelta

import pytest

import build_forecast as bf


class FakeOpenMeteo:
    def __init__(self, fail_air: bool = False):
        self.requests: list[tuple[str, dict]] = []
        self.fail_air = fail_air

    def __call__(self, url: str, params: dict):
        self.requests.append((url, params))
        lats = str(params["latitude"]).split(",")
        start = datetime(2026, 12, 9)
        days = params.get("past_days", 0) + params["forecast_days"]
        times = [(start + timedelta(hours=i)).strftime("%Y-%m-%dT%H:%M") for i in range(24 * days)]
        if "air-quality" in url:
            if self.fail_air:
                raise RuntimeError("air quality down")
            out = [
                {"hourly": {"time": times, "aerosol_optical_depth": [0.5] * len(times), "dust": [80.0] * len(times)}}
                for _ in lats
            ]
        else:
            sun = [max(0.0, 900 * (1 - abs((i % 24) - 12) / 6)) for i in range(len(times))]
            dates = sorted({t[:10] for t in times})
            out = [
                {
                    "hourly": {
                        "time": times,
                        "global_tilted_irradiance": sun,
                        "temperature_2m": [30.0] * len(times),
                        "precipitation": [0.0] * len(times),
                        "wind_gusts_10m": [25.0] * len(times),
                    },
                    "daily": {
                        "time": dates,
                        "sunrise": [d + "T06:10" for d in dates],
                        "sunset": [d + "T17:30" for d in dates],
                    },
                }
                for _ in lats
            ]
        return out if len(out) > 1 else out[0]


def run(env: dict | None = None, fail_air: bool = False):
    areas = bf.load_areas()
    fake = FakeOpenMeteo(fail_air)
    files, index, calls = bf.build(areas, fake, bf.endpoints(env or {}))
    return areas, fake, files, index, calls


def test_every_area_schema_valid_recent_and_under_300_calls():
    t0 = datetime.now(UTC)
    areas, fake, files, index, calls = run()
    bf.validate(files, index, [a.id for a in areas])
    assert len(files) == len(areas) == 36
    assert calls < 300
    assert calls == len(areas) * 5
    assert len(fake.requests) <= 32  # batched: 9 tilt groups × 3 facings + flat + air quality
    for f in files.values():
        gen = datetime.fromisoformat(f["generated_at"].replace("Z", "+00:00"))
        assert abs(gen - t0) < timedelta(minutes=15)
        assert f["dust_checked"] is True
        assert set(f["hours"][12]["gti"]) == {"south", "east", "west", "flat"}
        assert f["attribution"] == "Weather data by Open-Meteo.com (CC BY 4.0)"


def test_files_are_written(tmp_path):
    areas, _, files, index, _ = run()
    bf.write(tmp_path, files, index)
    assert sorted(p.stem for p in (tmp_path / "forecast").glob("*.json")) == sorted([a.id for a in areas] + ["index"])


def test_each_request_uses_one_tilt_matching_the_areas_latitude():
    areas, fake, *_ = run()
    by_id = {a.id: a for a in areas}
    lat_to_area = {f"{a.lat:.4f}": a for a in by_id.values()}
    for url, p in fake.requests:
        if "air-quality" in url:
            continue
        for lat in p["latitude"].split(","):
            a = lat_to_area[lat]
            expected = 0.0 if p["azimuth"] == 0.0 and p["tilt"] == 0.0 else round(abs(a.lat))
            assert p["tilt"] == expected


def test_free_domain_without_key():
    *_, fake, _, _, _ = run({})
    for url, p in fake.requests:
        assert url.startswith(("https://api.open-meteo.com/", "https://air-quality-api.open-meteo.com/"))
        assert "apikey" not in p


def test_customer_domain_with_key():
    _, fake, *_ = run({"OPENMETEO_API_KEY": "test-key-123"})
    for url, p in fake.requests:
        assert url.startswith(
            ("https://customer-api.open-meteo.com/", "https://customer-air-quality-api.open-meteo.com/")
        )
        assert p["apikey"] == "test-key-123"


def test_blank_key_means_free_domain():
    assert not bf.endpoints({"OPENMETEO_API_KEY": "  "}).commercial


def test_air_quality_down_still_publishes_without_dust():
    areas, _, files, index, _ = run(fail_air=True)
    bf.validate(files, index, [a.id for a in areas])
    assert all(f["dust_checked"] is False for f in files.values())


def test_missing_area_fails_the_run():
    areas, _, files, index, _ = run()
    files.pop(areas[0].id)
    with pytest.raises(ValueError):
        bf.validate(files, index, [a.id for a in areas])
