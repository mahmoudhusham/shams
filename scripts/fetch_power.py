"""Fetch NASA POWER monthly climatology for every area in data/areas.csv.

Writes data/climatology/{area}.json with monthly all-sky irradiance on a
horizontal surface (kWh/m²/day = peak sun-hours), mean air temperature,
extreme monthly min / max (used for the cold-morning Voc check) and mean
daily range at 2 m. Public API, no auth. Run once; results are bundled.

    python scripts/fetch_power.py [--only omdurman,khartoum] [--force]
"""
from __future__ import annotations

import argparse
import csv
import json
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API = (
    "https://power.larc.nasa.gov/api/temporal/climatology/point"
    "?parameters=ALLSKY_SFC_SW_DWN,T2M,T2M_MIN,T2M_MAX,T2M_RANGE"
    "&community=RE&longitude={lon}&latitude={lat}&format=JSON"
)
MONTHS = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]


def fetch(lat: float, lon: float) -> dict:
    req = urllib.request.Request(
        API.format(lat=lat, lon=lon), headers={"User-Agent": "shams-data-script/1.0"}
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def to_climatology(area_id: str, lat: float, lon: float, raw: dict) -> dict:
    p = raw["properties"]["parameter"]
    months = []
    for i, m in enumerate(MONTHS, start=1):
        months.append(
            {
                "month": i,
                "ghi_kwh_m2_day": round(float(p["ALLSKY_SFC_SW_DWN"][m]), 3),
                "t2m_c": round(float(p["T2M"][m]), 2),
                "t2m_min_c": round(float(p["T2M_MIN"][m]), 2),
                "t2m_max_c": round(float(p["T2M_MAX"][m]), 2),
                "t2m_range_c": round(float(p["T2M_RANGE"][m]), 2),
            }
        )
    return {
        "area": area_id,
        "lat": lat,
        "lon": lon,
        "source": "NASA POWER climatology (power.larc.nasa.gov)",
        "months": months,
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--force", action="store_true")
    a = ap.parse_args()
    only = {s for s in a.only.split(",") if s}
    out = ROOT / "data" / "climatology"
    out.mkdir(parents=True, exist_ok=True)
    with open(ROOT / "data" / "areas.csv", encoding="utf-8") as f:
        areas = list(csv.DictReader(f))
    for row in areas:
        aid = row["id"]
        if only and aid not in only:
            continue
        dest = out / f"{aid}.json"
        if dest.exists() and not a.force:
            continue
        lat, lon = float(row["lat"]), float(row["lon"])
        for attempt in range(3):
            try:
                clim = to_climatology(aid, lat, lon, fetch(lat, lon))
                break
            except Exception as e:  # noqa: BLE001 - retry on any network error
                print(f"{aid}: {e} (attempt {attempt + 1})")
                time.sleep(3)
        else:
            continue
        dest.write_text(json.dumps(clim, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"{aid}: ok")
        time.sleep(1)


if __name__ == "__main__":
    main()
