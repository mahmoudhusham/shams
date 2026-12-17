"""Quarterly battery-quality tables from the opt-in anonymous test summaries.

    DATABASE_URL=postgresql://... python scripts/quality_report.py --quarter 2026Q4 --out report.md

One row per state/city × chemistry × quarter: count, median capacity ratio,
share below 0.6, and share with each safety warning. Only tests the server
counted are used. A cell is shown only with at least 20 tests from at least
10 install IDs, otherwise "not enough data". Medians, not means. Published
quarterly, never live, and never finer than city: in a war, a map of who owns
valuable equipment is a looting map.
"""

from __future__ import annotations

import argparse
import os
import statistics
from collections import defaultdict
from collections.abc import Iterable

MIN_TESTS = 20
MIN_IDS = 10
WARNINGS = ("overVoltage", "overload", "surge", "bankMismatch", "chargeCurrent")
NOT_ENOUGH = "not enough data"


def quarter(year: int, month: int) -> str:
    return f"{year}Q{(month - 1) // 3 + 1}"


def build_report(rows: Iterable[dict]) -> list[dict]:
    cells: dict[tuple, list[dict]] = defaultdict(list)
    for r in rows:
        if r.get("status", "counted") != "counted":
            continue
        cells[(r["state"], r["city"], r["chemistry"], quarter(int(r["year"]), int(r["month"])))].append(r)
    out = []
    for (state, city, chem, q), rs in sorted(cells.items()):
        ids = {r["install_id"] for r in rs}
        row: dict = {"state": state, "city": city, "chemistry": chem, "quarter": q}
        if len(rs) < MIN_TESTS or len(ids) < MIN_IDS:
            row.update({"count": NOT_ENOUGH, "median_ratio": NOT_ENOUGH, "share_below_0_6": NOT_ENOUGH})
            row.update({f"share_{w}": NOT_ENOUGH for w in WARNINGS})
        else:
            ratios = [float(r["capacity_ratio"]) for r in rs]
            row.update(
                {
                    "count": len(rs),
                    "median_ratio": round(statistics.median(ratios), 2),
                    "share_below_0_6": round(sum(x < 0.6 for x in ratios) / len(rs), 2),
                }
            )
            for w in WARNINGS:
                fired = sum(bool((r.get("safety_warnings") or {}).get(w)) for r in rs)
                row[f"share_{w}"] = round(fired / len(rs), 2)
        out.append(row)
    return out


def to_markdown(table: list[dict]) -> str:
    if not table:
        return "No data.\n"
    cols = list(table[0])
    lines = ["| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    lines += ["| " + " | ".join(str(r[c]) for c in cols) + " |" for r in table]
    return "\n".join(lines) + "\n"


def fetch_rows(url: str, q: str | None) -> list[dict]:
    import psycopg
    from psycopg.rows import dict_row

    with psycopg.connect(url, row_factory=dict_row) as c:
        rows = c.execute(
            "SELECT install_id, state, city, chemistry, year, month, capacity_ratio, safety_warnings, status "
            "FROM contributions WHERE status = 'counted'"
        ).fetchall()
    return [r for r in rows if q is None or quarter(r["year"], r["month"]) == q]


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--quarter", help="e.g. 2026Q4 (default: all quarters)")
    p.add_argument("--out", default="quality_report.md")
    a = p.parse_args()
    table = build_report(fetch_rows(os.environ["DATABASE_URL"], a.quarter))
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(to_markdown(table))
    print(f"wrote {len(table)} cells to {a.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
