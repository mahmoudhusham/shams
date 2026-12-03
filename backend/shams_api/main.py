"""HTTP API used by the Shams app.

The app works without this server (cache, then bundled climatology); the
server only exists so that phones never call Open-Meteo directly.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Literal

import httpx
from fastapi import Depends, FastAPI, HTTPException, Query, Response

from . import ATTRIBUTION
from .areas import climatology, load_areas
from .config import Settings
from .db import Store, utcnow
from .openmeteo import BudgetExceeded, OpenMeteo

Facing = Literal["south", "east", "west", "flat"]

try:
    from zoneinfo import ZoneInfo

    _TZ: timezone | ZoneInfo = ZoneInfo("Africa/Khartoum")
except Exception:  # tzdata missing (e.g. slim Windows Python): Sudan is UTC+2
    _TZ = timezone(timedelta(hours=2))


def local_now() -> datetime:
    return utcnow().astimezone(_TZ).replace(tzinfo=None)


def create_app(settings: Settings | None = None, store: Store | None = None, om: OpenMeteo | None = None) -> FastAPI:
    s = settings or Settings.from_env()
    st = store or Store(s.db_path)
    client = om or OpenMeteo(s, st)
    app = FastAPI(
        title="Shams API",
        version="1.0.0",
        description=f"Cached solar forecasts for Sudan. {ATTRIBUTION}.",
    )

    def area_or_404(area: str = Query(..., min_length=1, max_length=64)):
        a = load_areas(s.data_dir).get(area)
        if a is None:
            raise HTTPException(404, f"unknown area '{area}'")
        return a

    @app.get("/health")
    def health() -> dict:
        n, oldest = st.forecast_stats()
        return {
            "status": "ok",
            "areas": len(load_areas(s.data_dir)),
            "forecasts_cached": n,
            "oldest_forecast": oldest,
            "last_refresh": st.last_refresh(),
            "calls_today": st.calls_today(),
            "call_budget": s.daily_call_budget,
        }

    @app.get("/forecast")
    def forecast(response: Response, facing: Facing = "south", a=Depends(area_or_404)) -> dict:
        f = st.get_forecast(a.id, facing)
        if f is None:
            # The app then shows its cached copy or monthly averages.
            raise HTTPException(503, "forecast not yet available; use cache or climatology")
        fetched = datetime.fromisoformat(f["fetched_at"].replace("Z", "+00:00"))
        response.headers["Cache-Control"] = "public, max-age=1800"
        return {**f, "age_s": int((utcnow() - fetched).total_seconds())}

    @app.get("/now")
    def now(facing: Facing = "south", a=Depends(area_or_404)) -> dict:
        """Current tilted irradiance + air temperature for the noon panel check."""
        cached = st.get_now(a.id, facing, s.now_ttl_s)
        if cached:
            return cached
        try:
            cur = client.current_raw(a, facing)["current"]
            out = {
                "area": a.id,
                "facing": facing,
                "time": cur["time"],
                "gti": max(0.0, float(cur["global_tilted_irradiance"] or 0)),
                "temp": float(cur["temperature_2m"]),
                "source": "live",
                "attribution": ATTRIBUTION,
            }
            st.put_now(a.id, facing, out)
            return out
        except (BudgetExceeded, httpx.HTTPError, KeyError, TypeError, ValueError):
            pass
        f = st.get_forecast(a.id, facing)
        if f is None:
            raise HTTPException(503, "no current data; try again later")
        out = interpolate_now(f, local_now())
        if out is None:
            raise HTTPException(503, "forecast does not cover the current time")
        return {"area": a.id, "facing": facing, **out, "source": "forecast", "attribution": ATTRIBUTION}

    @app.get("/climatology")
    def clim(a=Depends(area_or_404)) -> dict:
        c = climatology(s.data_dir, a.id)
        if c is None:
            raise HTTPException(404, "no climatology for this area")
        return c

    @app.get("/areas")
    def areas() -> list[dict]:
        return [{"id": a.id, "name_en": a.name_en, "lat": a.lat, "lon": a.lon} for a in load_areas(s.data_dir).values()]

    return app


def interpolate_now(forecast: dict, now: datetime) -> dict | None:
    """Linear interpolation between the two forecast hours around `now`."""
    hours = forecast.get("hours", [])
    for h0, h1 in zip(hours, hours[1:], strict=False):
        t0 = datetime.fromisoformat(h0["time"])
        t1 = datetime.fromisoformat(h1["time"])
        if t0 <= now <= t1:
            w = (now - t0).total_seconds() / max(1.0, (t1 - t0).total_seconds())
            gti = (1 - w) * (h0["gti"] or 0) + w * (h1["gti"] or 0)
            t_0 = h0["temp"] if h0["temp"] is not None else h1["temp"]
            t_1 = h1["temp"] if h1["temp"] is not None else t_0
            if t_0 is None:
                return None
            return {
                "time": now.replace(microsecond=0).isoformat(),
                "gti": round(gti, 1),
                "temp": round((1 - w) * t_0 + w * t_1, 1),
            }
    return None
