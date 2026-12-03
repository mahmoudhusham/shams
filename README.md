# Shams (شمس) — solar helper for Sudanese households

An offline-first Android app (Flutter) that helps families:

1. check whether a solar system is sized right (before or after buying),
2. find out whether a battery or panel delivers what its label claims,
3. plan each night: *"Tonight your fridge and 2 fans will run until 3:40 am."*

The product spec, hard rules and acceptance tests are in [CLAUDE.md](CLAUDE.md).

## Repository layout

| Path | What it is |
|---|---|
| [packages/shams_engine](packages/shams_engine) | Pure-Dart calculation engine. It has no UI code and is fully unit-tested. Covers hourly simulation, sizing, safety, truth checks, soiling, dust, ageing and the correction model. |
| [app](app) | The Flutter app: Arabic RTL first, works offline, picture-first Quick Start. |
| [data](data) | Bundled data: areas, appliances, chemistry, monthly AOD normals and NASA POWER climatology. |
| [scripts](scripts) | One-off data fetchers and `sync_assets.py`, which copies `data/` into the app's assets. |
| [backend](backend) | FastAPI + SQLite cache of Open-Meteo forecasts, in Docker with a cron refresh every 3 h. |
| [ml](ml) | Correction model (robust median ratio + season + dust anomaly), walk-forward MAPE, MLflow tracking/registry and a drift check. |
| [design-system/shams](design-system/shams) | Design tokens and rules: night indigo + solar amber. |
| [.github/workflows/ci.yml](.github/workflows/ci.yml) | Lint and tests for every part, a debug APK, and the Docker image build plus a smoke test. |

## Running it

Flutter 3.50 (stable) and Python 3.12 are needed.

```powershell
# Engine: all CLAUDE.md calculation acceptance tests
cd packages/shams_engine; dart test
```

```powershell
# App: widget acceptance tests, then run on a phone or emulator
cd app; flutter test; flutter run --dart-define=SHAMS_API=https://your-server
```

```powershell
# Backend
cd backend; pip install -r requirements-dev.txt; pytest
```

```powershell
docker compose -f backend/docker-compose.yml up --build
```

```powershell
# ML: synthetic logs come from the engine, then train, evaluate and register in MLflow
cd packages/shams_engine; dart run bin/synth_logs.dart
```

```powershell
cd ml; pip install -r requirements-dev.txt; pytest; python -m shams_ml.train
```

**Public forecast server:** on a Linux server with Docker, point a domain at it, then run `DOMAIN=your.domain docker compose -f backend/docker-compose.prod.yml up -d --build` (Caddy adds HTTPS). Set the GitHub Actions variable `SHAMS_API` to `https://your.domain` and re-run CI; the APK it builds uses that server.

After changing anything in `data/`, run `python scripts/sync_assets.py`. CI fails if the app's copy is out of date.

## How the pieces fit

- **Offline first.** The app ships `areas.csv` and 36 NASA POWER climatology files, so every screen works with no network.
- **Online.** The app calls the backend `/forecast?area=&facing=` and caches the answer with its timestamp. If the backend is down, Home shows *"Last forecast 3 h ago (server not reachable)"*. With no cache it shows *"Offline estimate (no forecast)"*.
- **Phones never call Open-Meteo.** The backend refreshes 36 areas × (4 facings + 1 air-quality call) every 3 h. That is about 1,440 calls a day, against a hard daily budget of 9,000 (the free tier allows fewer than 10,000).
- **Attribution.** "Weather data by Open-Meteo.com (CC BY 4.0)" appears on every screen that shows forecast data, and in every API response.
- **Privacy.** There is no account and no GPS; the user picks an area from a list. Profiles, daily logs and battery tests stay on the phone, and Android backup is off.

## Data sources and licences

- **Forecast, irradiance on tilted panels (GTI) and air quality (AOD, dust):** [Open-Meteo](https://open-meteo.com), CC BY 4.0. Only the non-commercial free tier is used.
- **Monthly climatology:** [NASA POWER](https://power.larc.nasa.gov) (public, no auth).
- **Monthly AOD normals (`data/aod_normal.csv`):** computed by `scripts/fetch_aod_normal.py` from Open-Meteo Air Quality history for 2023–2024.

## ML: what is real and what is synthetic

There are **no real daily logs yet.** Logs never leave the phone, so a central dataset would need a future opt-in export. Until then, `packages/shams_engine/bin/synth_logs.dart` generates **synthetic** logs from the app's own PV model. The hidden truth in those logs includes:

- a household loss factor of 0.78–1.0,
- a true dust slope of 0.28, while the app assumes 0.35,
- unmodelled seasonal heat loss,
- true soiling and cleaning,
- forecast error and display rounding.

`true_*` columns are used only for evaluation.

Latest run (80 households × 2 years, 20 held-out households, walk-forward like the phone):

| Metric | Value |
|---|---|
| Daily PV MAPE, app model alone | 20.7% |
| Daily PV MAPE with per-household correction | 13.2% |
| Same, with the neutral prior instead of the fitted one | 13.2% |
| Dust slope implied by the fit (truth 0.28, app 0.35) | 0.32 |
| Drift alarm ("clean your panels?") precision / recall | 0.66 / 0.51 |

Most of the gain comes from each household's own logs, which run on the phone (`correction.dart`, mirrored in `ml/shams_ml/model.py`). On synthetic data the fitted global prior adds almost nothing over the neutral one. For that reason `train.py --publish` **refuses to ship a prior trained on synthetic data** unless you add `--allow-synthetic`, and the app keeps the neutral prior: intercept 1, no season or dust term.

## Known limits

- **Not yet tried on a real phone.** CI builds a debug APK; this repo was developed without an Android SDK. On-device OCR (ML Kit), the compass, text-to-speech, sharing and notifications have only been exercised through test fakes.
- **Approximate results.** Battery-test results are ±10–15%. Every "how was this calculated?" view lists its assumptions.
- **Warnings only.** The app never gives wiring or installation steps. Every safety warning ends with "Ask a qualified technician."
