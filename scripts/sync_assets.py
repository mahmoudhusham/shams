"""Copy bundled data (data/ and the registered ML prior) into the Flutter app's
assets. Run after changing anything in data/ or retraining the ML prior.

    python scripts/sync_assets.py
"""
from __future__ import annotations

import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "data"
DST = ROOT / "app" / "assets" / "data"


def main() -> None:
    (DST / "climatology").mkdir(parents=True, exist_ok=True)
    for name in ["areas.csv", "appliances.csv", "chemistry.csv", "aod_normal.csv",
                 "correction_prior.json"]:
        f = SRC / name
        if f.exists():
            shutil.copy2(f, DST / name)
    for f in (SRC / "climatology").glob("*.json"):
        shutil.copy2(f, DST / "climatology" / f.name)
    # Index of climatology files (Flutter can't list asset folders).
    ids = sorted(f.stem for f in (SRC / "climatology").glob("*.json"))
    (DST / "climatology" / "index.txt").write_text("\n".join(ids), encoding="utf-8")
    print(f"synced {len(ids)} climatology files to {DST}")


if __name__ == "__main__":
    main()
