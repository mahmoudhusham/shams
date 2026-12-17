"""Build the static forecast files published to GitHub Pages.

Run every 3 h by .github/workflows/forecast.yml:

    python scripts/build_forecast.py --out site

Writes `site/forecast/{area}.json` (all facings in one file) and
`site/forecast/index.json`. Phones download their area's file; they never
call Open-Meteo themselves.

Calls: Open-Meteo accepts many coordinates per request but only one panel
tilt, so areas are grouped by tilt (tilt = latitude, rounded). Open-Meteo
counts every location in a request as one call, so a run costs
areas × (4 facings + 1 air quality) = 36 × 5 = 180 calls (< 300; 8 runs a
day = 1,440 of the 10,000/day free-tier limit).

Licence: "Weather data by Open-Meteo.com (CC BY 4.0)". The free API is for
non-commercial use only: when the GitHub secret OPENMETEO_API_KEY is set the
script switches to the paid customer domains and sends the key.
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import sys
import time
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ATTRIBUTION = "Weather data by Open-Meteo.com (CC BY 4.0)"
FACINGS = ("south", "east", "west", "flat")
AZIMUTH = {"south": 0.0, "east": -90.0, "west": 90.0, "flat": 0.0}
MAX_LOCATIONS_PER_REQUEST = 20
TIMEZONE = "Africa/Khartoum"
FORECAST_DAYS = 4
AIR_QUALITY_DAYS = 5
SCHEMA_PATH = Path(__file__).with_name("forecast.schema.json")


@dataclass(frozen=True)
class Area:
    id: str
    lat: float
    lon: float


@dataclass(frozen=True)
class Endpoints:
    forecast: str
    air_quality: str
    api_key: str | None

    @property
    def commercial(self) -> bool:
        return self.api_key is not None


def endpoints(env: dict[str, str] | None = None) -> Endpoints:
    """Free domains, or the customer domains when OPENMETEO_API_KEY is set."""
    key = (env if env is not None else os.environ).get("OPENMETEO_API_KEY", "").strip()
    if key:
        return Endpoints(
            "https://customer-api.open-meteo.com/v1/forecast",
            "https://customer-air-quality-api.open-meteo.com/v1/air-quality",
            key,
        )
    return Endpoints(
        "https://api.open-meteo.com/v1/forecast",
        "https://air-quality-api.open-meteo.com/v1/air-quality",
        None,
    )


def load_areas(path: Path = ROOT / "data" / "areas.csv") -> list[Area]:
    with open(path, encoding="utf-8") as f:
        return [Area(r["id"], float(r["lat"]), float(r["lon"])) for r in csv.DictReader(f)]


def tilt_for(area: Area, facing: str) -> float:
    """Panel tilt = latitude (rule of thumb, the same the app assumes)."""
    return 0.0 if facing == "flat" else float(round(abs(area.lat)))


def request_plan(areas: list[Area]) -> list[tuple[str, float, list[Area]]]:
    """(facing, tilt, areas) groups, each at most MAX_LOCATIONS_PER_REQUEST."""
    plan = []
    for facing in FACINGS:
        by_tilt: dict[float, list[Area]] = {}
        for a in areas:
            by_tilt.setdefault(tilt_for(a, facing), []).append(a)
        for tilt in sorted(by_tilt):
            group = by_tilt[tilt]
            for i in range(0, len(group), MAX_LOCATIONS_PER_REQUEST):
                plan.append((facing, tilt, group[i : i + MAX_LOCATIONS_PER_REQUEST]))
    return plan


# A fetcher takes (url, params) and returns the decoded JSON.
Fetcher = Callable[[str, dict], object]


def http_fetcher(retries: int = 3, pause_s: float = 2.0) -> Fetcher:
    import httpx

    client = httpx.Client(timeout=30, headers={"User-Agent": "shams-forecast-workflow/1.0"})

    def fetch(url: str, params: dict) -> object:
        last: Exception | None = None
        for attempt in range(retries):
            try:
                r = client.get(url, params=params)
                r.raise_for_status()
                return r.json()
            except (httpx.HTTPError, ValueError) as e:
                last = e
                time.sleep(pause_s * (attempt + 1))
        raise RuntimeError(f"Open-Meteo request failed after {retries} tries: {last}")

    return fetch


class CallCounter:
    """Counts Open-Meteo calls the way Open-Meteo bills them (one per location)."""

    def __init__(self, fetch: Fetcher):
        self.fetch = fetch
        self.requests = 0
        self.calls = 0

    def __call__(self, url: str, params: dict) -> list[dict]:
        self.requests += 1
        self.calls += len(str(params["latitude"]).split(","))
        out = self.fetch(url, params)
        return out if isinstance(out, list) else [out]


def _coords(group: list[Area]) -> dict:
    return {
        "latitude": ",".join(f"{a.lat:.4f}" for a in group),
        "longitude": ",".join(f"{a.lon:.4f}" for a in group),
    }


def _col(hourly: dict, name: str, n: int) -> list:
    v = hourly.get(name)
    return v if isinstance(v, list) and len(v) == n else [None] * n


def build(areas: list[Area], fetch: Fetcher, ep: Endpoints, now: datetime | None = None) -> tuple[dict, dict, int]:
    """Returns ({area_id: file}, index, calls)."""
    counter = CallCounter(fetch)
    key = {"apikey": ep.api_key} if ep.api_key else {}

    # 1. Weather + GTI, grouped by facing and tilt.
    weather: dict[str, dict] = {}  # area -> {"times", "temp", "precip", "gust", "daily", "gti": {facing: [...]}}
    for facing, tilt, group in request_plan(areas):
        res = counter(
            ep.forecast,
            {
                **_coords(group),
                "hourly": "global_tilted_irradiance,temperature_2m,precipitation,wind_gusts_10m",
                "daily": "sunrise,sunset",
                "tilt": tilt,
                "azimuth": AZIMUTH[facing],
                "timezone": TIMEZONE,
                "past_days": 1,
                "forecast_days": FORECAST_DAYS,
                **key,
            },
        )
        if len(res) != len(group):
            raise RuntimeError(f"expected {len(group)} locations, got {len(res)}")
        for area, r in zip(group, res, strict=True):
            h = r["hourly"]
            n = len(h["time"])
            w = weather.setdefault(
                area.id,
                {
                    "times": h["time"],
                    "temp": _col(h, "temperature_2m", n),
                    "precip": _col(h, "precipitation", n),
                    "gust": _col(h, "wind_gusts_10m", n),
                    "daily": r.get("daily", {}),
                    "gti": {},
                    "tilt": {},
                },
            )
            gti = _col(h, "global_tilted_irradiance", n)
            w["gti"][facing] = dict(zip(h["time"], gti, strict=True))
            w["tilt"][facing] = tilt

    # 2. Dust in the sky (one request per chunk of locations). Optional.
    air: dict[str, dict[str, tuple]] = {}
    for i in range(0, len(areas), MAX_LOCATIONS_PER_REQUEST):
        group = areas[i : i + MAX_LOCATIONS_PER_REQUEST]
        try:
            res = counter(
                ep.air_quality,
                {
                    **_coords(group),
                    "hourly": "aerosol_optical_depth,dust",
                    "timezone": TIMEZONE,
                    "past_days": 1,
                    "forecast_days": AIR_QUALITY_DAYS,
                    **key,
                },
            )
        except RuntimeError as e:
            print(f"warning: air quality failed ({e}); dust not checked", file=sys.stderr)
            continue
        for area, r in zip(group, res, strict=False):
            ah = r.get("hourly", {})
            m = len(ah.get("time", []))
            air[area.id] = {
                t: (a, d)
                for t, a, d in zip(
                    ah.get("time", []), _col(ah, "aerosol_optical_depth", m), _col(ah, "dust", m), strict=True
                )
            }

    generated = (now or datetime.now(UTC)).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    files: dict[str, dict] = {}
    for area in areas:
        w = weather.get(area.id)
        if w is None or set(w["gti"]) != set(FACINGS):
            raise RuntimeError(f"missing forecast for {area.id}")
        aq = air.get(area.id, {})
        hours = []
        for i, t in enumerate(w["times"]):
            a, d = aq.get(t, (None, None))
            hours.append(
                {
                    "time": t,
                    "gti": {f: max(0.0, w["gti"][f].get(t) or 0.0) for f in FACINGS},
                    "temp": w["temp"][i],
                    "aod": a,
                    "dust": d,
                    "precip": w["precip"][i],
                    "gust": w["gust"][i],
                }
            )
        daily = w["daily"]
        files[area.id] = {
            "area": area.id,
            "generated_at": generated,
            "timezone": TIMEZONE,
            "tilt": w["tilt"],
            "dust_checked": bool(aq),
            "hours": hours,
            "daily": [
                {"date": d, "sunrise": sr, "sunset": ss}
                for d, sr, ss in zip(
                    daily.get("time", []), daily.get("sunrise", []), daily.get("sunset", []), strict=False
                )
            ],
            "attribution": ATTRIBUTION,
        }
    index = {
        "generated_at": generated,
        "attribution": ATTRIBUTION,
        "open_meteo_calls": counter.calls,
        "areas": [{"id": a.id, "file": f"{a.id}.json", "generated_at": generated} for a in areas],
    }
    return files, index, counter.calls


def validate(files: dict[str, dict], index: dict, area_ids: list[str]) -> None:
    import jsonschema

    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    for f in files.values():
        jsonschema.validate(f, schema)
    missing = set(area_ids) - set(files)
    if missing:
        raise ValueError(f"no forecast for {sorted(missing)}")
    if {a["id"] for a in index["areas"]} != set(area_ids):
        raise ValueError("index does not list every area")


def write(out: Path, files: dict[str, dict], index: dict) -> None:
    d = out / "forecast"
    d.mkdir(parents=True, exist_ok=True)
    for area_id, f in files.items():
        (d / f"{area_id}.json").write_text(json.dumps(f, separators=(",", ":")), encoding="utf-8")
    (d / "index.json").write_text(json.dumps(index, indent=1), encoding="utf-8")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", type=Path, default=ROOT / "site")
    p.add_argument("--max-calls", type=int, default=300)
    args = p.parse_args()
    areas = load_areas()
    ep = endpoints()
    print(f"Open-Meteo: {'customer (commercial) API' if ep.commercial else 'free non-commercial API'}")
    files, index, calls = build(areas, http_fetcher(), ep)
    if calls >= args.max_calls:
        print(f"error: {calls} calls, limit {args.max_calls}", file=sys.stderr)
        return 1
    validate(files, index, [a.id for a in areas])
    write(args.out, files, index)
    print(f"wrote {len(files)} area files using {calls} Open-Meteo calls")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
