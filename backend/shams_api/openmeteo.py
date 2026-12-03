"""Open-Meteo client (forecast + air quality), with a daily call budget.

Attribution required by the licence: "Weather data by Open-Meteo.com (CC BY 4.0)".
"""

from __future__ import annotations

from datetime import datetime

import httpx

from . import ATTRIBUTION
from .areas import Area, tilt_azimuth
from .config import Settings
from .db import Store, utcnow


class BudgetExceeded(RuntimeError):
    """Daily Open-Meteo call budget used up; serve cached data instead."""


class OpenMeteo:
    def __init__(self, settings: Settings, store: Store, client: httpx.Client | None = None):
        self.s = settings
        self.store = store
        self.client = client or httpx.Client(
            timeout=settings.request_timeout_s,
            headers={"User-Agent": "shams-solar-helper/1.0 (non-commercial)"},
        )

    def _get(self, url: str, params: dict) -> dict:
        if self.store.calls_today() >= self.s.daily_call_budget:
            raise BudgetExceeded(f"{self.s.daily_call_budget} calls used today")
        self.store.count_call()
        r = self.client.get(url, params=params)
        r.raise_for_status()
        return r.json()

    # ------------------------------------------------------------------ data
    def forecast_raw(self, area: Area, facing: str) -> dict:
        tilt, azimuth = tilt_azimuth(area, facing)
        return self._get(
            self.s.forecast_url,
            {
                "latitude": area.lat,
                "longitude": area.lon,
                "hourly": "global_tilted_irradiance,temperature_2m,precipitation,wind_gusts_10m",
                "daily": "sunrise,sunset",
                "tilt": tilt,
                "azimuth": azimuth,
                "timezone": self.s.timezone,
                "past_days": 1,
                "forecast_days": self.s.forecast_days,
            },
        )

    def air_quality_raw(self, area: Area) -> dict:
        return self._get(
            self.s.air_quality_url,
            {
                "latitude": area.lat,
                "longitude": area.lon,
                "hourly": "aerosol_optical_depth,dust",
                "timezone": self.s.timezone,
                "past_days": 1,
                "forecast_days": self.s.air_quality_days,
            },
        )

    def current_raw(self, area: Area, facing: str) -> dict:
        tilt, azimuth = tilt_azimuth(area, facing)
        return self._get(
            self.s.forecast_url,
            {
                "latitude": area.lat,
                "longitude": area.lon,
                "current": "global_tilted_irradiance,temperature_2m",
                "tilt": tilt,
                "azimuth": azimuth,
                "timezone": self.s.timezone,
            },
        )


def _col(hourly: dict, name: str, n: int) -> list:
    v = hourly.get(name)
    return v if isinstance(v, list) and len(v) == n else [None] * n


def merge_payload(
    area: Area, facing: str, forecast: dict, air: dict | None, fetched_at: datetime | None = None
) -> dict:
    """Shape the app reads (see Forecast.fromJson in the engine)."""
    h = forecast["hourly"]
    times: list[str] = h["time"]
    n = len(times)
    gti = _col(h, "global_tilted_irradiance", n)
    temp = _col(h, "temperature_2m", n)
    precip = _col(h, "precipitation", n)
    gust = _col(h, "wind_gusts_10m", n)
    aq: dict[str, tuple] = {}
    if air and "hourly" in air:
        ah = air["hourly"]
        m = len(ah.get("time", []))
        for t, a, d in zip(ah.get("time", []), _col(ah, "aerosol_optical_depth", m), _col(ah, "dust", m), strict=False):
            aq[t] = (a, d)
    hours = []
    for i, t in enumerate(times):
        a, d = aq.get(t, (None, None))
        hours.append(
            {
                "time": t,
                "gti": max(0.0, gti[i] or 0.0),
                "temp": temp[i],
                "aod": a,
                "dust": d,
                "precip": precip[i],
                "gust": gust[i],
            }
        )
    daily = forecast.get("daily", {})
    days = [
        {"date": d, "sunrise": sr, "sunset": ss}
        for d, sr, ss in zip(daily.get("time", []), daily.get("sunrise", []), daily.get("sunset", []), strict=False)
    ]
    tilt, azimuth = tilt_azimuth(area, facing)
    return {
        "area": area.id,
        "facing": facing,
        "tilt": tilt,
        "azimuth": azimuth,
        "fetched_at": (fetched_at or utcnow()).isoformat().replace("+00:00", "Z"),
        "dust_checked": bool(aq),
        "hours": hours,
        "daily": days,
        "attribution": ATTRIBUTION,
    }
