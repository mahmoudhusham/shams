"""Scheduled job: refresh every area × facing (run by container cron every 3 h).

Calls per run = areas × (4 facings + 1 air quality) = 36 × 5 = 180;
8 runs a day = 1,440 calls, far below Open-Meteo's 10,000/day free limit.

    python -m shams_api.refresh [--area omdurman]
"""

from __future__ import annotations

import argparse
import logging
import time

import httpx

from .areas import FACINGS, load_areas
from .config import Settings
from .db import Store, utcnow
from .openmeteo import BudgetExceeded, OpenMeteo, merge_payload

log = logging.getLogger("shams.refresh")


def refresh(
    settings: Settings,
    store: Store,
    client: OpenMeteo | None = None,
    only: list[str] | None = None,
    pause_s: float = 0.2,
) -> tuple[int, int]:
    om = client or OpenMeteo(settings, store)
    areas = load_areas(settings.data_dir)
    started = utcnow()
    ok = failed = 0
    for area_id, area in areas.items():
        if only and area_id not in only:
            continue
        try:
            air = om.air_quality_raw(area)
        except BudgetExceeded:
            log.warning("call budget reached; stopping refresh")
            break
        except (httpx.HTTPError, ValueError) as e:
            log.warning("air quality %s failed: %s (dust not checked)", area_id, e)
            air = None
        for facing in FACINGS:
            try:
                raw = om.forecast_raw(area, facing)
                store.put_forecast(area_id, facing, merge_payload(area, facing, raw, air))
                ok += 1
            except BudgetExceeded:
                log.warning("call budget reached; keeping cached forecasts")
                store.log_refresh(started, ok, failed)
                return ok, failed
            except (httpx.HTTPError, KeyError, ValueError) as e:
                log.warning("forecast %s/%s failed: %s (keeping last cache)", area_id, facing, e)
                failed += 1
            if pause_s:
                time.sleep(pause_s)
    store.log_refresh(started, ok, failed)
    log.info("refresh done: %d ok, %d failed", ok, failed)
    return ok, failed


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--area", action="append", help="only these area ids")
    args = p.parse_args()
    s = Settings.from_env()
    refresh(s, Store(s.db_path), only=args.area)


if __name__ == "__main__":
    main()
