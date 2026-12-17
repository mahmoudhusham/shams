"""The contribution payload. Built from data/share_allowlist.json so the
schema, the app and privacy.html cannot drift apart. Unknown fields are
rejected."""

from __future__ import annotations

import csv
import json
from functools import lru_cache
from pathlib import Path
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator


@lru_cache(maxsize=2)
def allowlist(data_dir: Path) -> dict[str, Any]:
    return json.loads((data_dir / "share_allowlist.json").read_text(encoding="utf-8"))


@lru_cache(maxsize=2)
def places(data_dir: Path) -> frozenset[tuple[str, str]]:
    """(state, city) pairs the app may send (Khartoum state → 3 cities)."""
    with open(data_dir / "areas.csv", encoding="utf-8") as f:
        return frozenset((r["state_en"], r["share_city"]) for r in csv.DictReader(f))


def _multiple(v: float, step: float) -> bool:
    return abs(v / step - round(v / step)) < 1e-6


class Contribution(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)

    install_id: str = Field(pattern=r"^[0-9a-f]{32}$")
    app_version: str = Field(min_length=1, max_length=20, pattern=r"^[0-9A-Za-z.+\-]+$")
    state: str = Field(min_length=1, max_length=40)
    city: str = Field(min_length=1, max_length=40)
    month: int = Field(ge=1, le=12)
    year: int = Field(ge=2024, le=2100)
    chemistry: str
    bank_v: float = Field(gt=0, le=100)
    label_wh: int = Field(gt=0, le=100_000)
    age_band: str
    location: str
    capacity_ratio: float = Field(ge=0, le=3)
    outcome: str
    system_kwp: float | None = Field(default=None, ge=0, le=100)
    sizing_status: str | None = None
    safety_warnings: dict[str, bool] | None = None

    @field_validator("label_wh")
    @classmethod
    def _wh(cls, v: int) -> int:
        if v % 500:
            raise ValueError("label_wh must be rounded to 500 Wh")
        return v

    @field_validator("capacity_ratio")
    @classmethod
    def _ratio(cls, v: float) -> float:
        if not _multiple(v, 0.05):
            raise ValueError("capacity_ratio must be rounded to 0.05")
        return round(v, 2)

    @field_validator("system_kwp")
    @classmethod
    def _kwp(cls, v: float | None) -> float | None:
        if v is not None and not _multiple(v, 0.5):
            raise ValueError("system_kwp must be rounded to 0.5")
        return v

    def check_against(self, data_dir: Path) -> None:
        al = allowlist(data_dir)
        enums = al["enums"]
        for field in ("chemistry", "age_band", "location", "outcome"):
            if getattr(self, field) not in enums[field]:
                raise ValueError(f"{field} not allowed")
        if self.sizing_status is not None and self.sizing_status not in enums["sizing_status"]:
            raise ValueError("sizing_status not allowed")
        if self.safety_warnings is not None and not set(self.safety_warnings) <= set(enums["safety_warnings"]):
            raise ValueError("unknown safety warning")
        if (self.state, self.city) not in places(data_dir):
            raise ValueError("state/city not allowed (Khartoum state areas are sent as Khartoum, Omdurman or Bahri)")
