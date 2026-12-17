"""Compute monthly normal aerosol optical depth per area.

Uses Open-Meteo Air Quality API history (CAMS, CC BY 4.0) — hourly
`aerosol_optical_depth` over the given years, averaged per calendar month.
Writes data/aod_normal.csv (area, m1..m12). Weather data by Open-Meteo.com.

    python scripts/fetch_aod_normal.py [--start 2023-01-01 --end 2024-12-31]
"""

from __future__ import annotations

import argparse
import csv
import json
import time
import urllib.request
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API = (
    "https://air-quality-api.open-meteo.com/v1/air-quality"
    "?latitude={lat}&longitude={lon}&hourly=aerosol_optical_depth"
    "&start_date={start}&end_date={end}&timezone=Africa%2FKhartoum"
)


def monthly_means(times: list[str], values: list[float | None]) -> list[float]:
    acc: dict[int, list[float]] = defaultdict(list)
    for t, v in zip(times, values, strict=False):
        if v is not None:
            acc[int(t[5:7])].append(float(v))
    out = []
    for m in range(1, 13):
        vals = acc.get(m)
        out.append(round(sum(vals) / len(vals), 3) if vals else float("nan"))
    # Fill gaps with the annual mean.
    good = [v for v in out if v == v]
    mean = sum(good) / len(good) if good else 0.4
    return [v if v == v else round(mean, 3) for v in out]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--start", default="2023-01-01")
    ap.add_argument("--end", default="2024-12-31")
    a = ap.parse_args()
    with open(ROOT / "data" / "areas.csv", encoding="utf-8") as f:
        areas = list(csv.DictReader(f))
    rows = []
    for row in areas:
        url = API.format(lat=row["lat"], lon=row["lon"], start=a.start, end=a.end)
        req = urllib.request.Request(url, headers={"User-Agent": "shams-data-script/1.0"})
        for attempt in range(3):
            try:
                with urllib.request.urlopen(req, timeout=90) as r:
                    data = json.load(r)
                break
            except Exception as e:  # noqa: BLE001
                print(f"{row['id']}: {e} (attempt {attempt + 1})")
                time.sleep(5)
        else:
            continue
        h = data["hourly"]
        means = monthly_means(h["time"], h["aerosol_optical_depth"])
        rows.append([row["id"], *means])
        print(row["id"], means)
        time.sleep(1.5)
    with open(ROOT / "data" / "aod_normal.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["area", *[f"m{i}" for i in range(1, 13)]])
        w.writerows(rows)


if __name__ == "__main__":
    main()
