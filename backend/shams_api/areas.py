"""Bundled area list (same `data/areas.csv` the app ships with)."""

from __future__ import annotations

import csv
import json
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

FACINGS = ("south", "east", "west", "flat")


@dataclass(frozen=True)
class Area:
    id: str
    name_en: str
    lat: float
    lon: float


@lru_cache(maxsize=4)
def load_areas(data_dir: Path) -> dict[str, Area]:
    with open(data_dir / "areas.csv", encoding="utf-8") as f:
        return {r["id"]: Area(r["id"], r["name_en"], float(r["lat"]), float(r["lon"])) for r in csv.DictReader(f)}


def climatology(data_dir: Path, area_id: str) -> dict | None:
    p = data_dir / "climatology" / f"{area_id}.json"
    if not p.exists():
        return None
    return json.loads(p.read_text(encoding="utf-8"))


def tilt_azimuth(area: Area, facing: str) -> tuple[float, float]:
    """Panel tilt = latitude (rule of thumb); Open-Meteo azimuth 0 = south."""
    if facing == "flat":
        return 0.0, 0.0
    tilt = round(abs(area.lat))
    azimuth = {"south": 0.0, "east": -90.0, "west": 90.0}[facing]
    return float(tilt), azimuth
