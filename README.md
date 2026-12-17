# Shams (شمس) — solar helper for Sudanese households

An offline-first Android app (Flutter) that helps families:

1. check whether a solar system is sized right (before or after buying),
2. find out whether a battery or panel delivers what its label claims,
3. plan each night: *"Tonight your fridge and 2 fans will run until 3:40 am."*

The product spec, hard rules and acceptance tests are in [CLAUDE.md](CLAUDE.md).

## Install on your phone

1. Open the project's **[Releases](https://github.com/mahmoudhusham/shams/releases)** page on the phone.
2. Download `shams-arm64-v8a-play-release-signed.apk` (most phones; `armeabi-v7a` for older ones). Installers who bought a code take the `direct` APK instead: it adds installer mode.
3. Open the file and allow "install unknown apps" for your browser or file manager when Android asks.

The APK is under 30 MB, so it can also be passed phone to phone by Bluetooth or Xender. Quick Start works in airplane mode.

## Repository layout

| Path | What it is |
|---|---|
| [packages/shams_engine](packages/shams_engine) | Pure-Dart calculation engine. It has no UI code and is fully unit-tested. Covers hourly simulation, sizing, safety, truth checks, soiling, dust, ageing, the correction model, the share payload, installer reports and the system QR code. |
| [app](app) | The Flutter app: Arabic RTL first, works offline, picture-first Quick Start, SQLite storage. Two builds: `play` (`lib/main_play.dart`, family app only) and `direct` (`lib/main_direct.dart`, family app + installer mode in `lib/installer/`). |
| [data](data) | Bundled data: areas, appliances, chemistry, monthly AOD normals, NASA POWER climatology, and `share_allowlist.json` (the only fields an anonymous test summary may contain). |
| [scripts](scripts) | `build_forecast.py` (forecast files for GitHub Pages), `issue_code.py` (installer activation codes), `quality_report.py` (quarterly battery-quality tables), data fetchers and `sync_assets.py`. |
| [backend](backend) | FastAPI with only `/health` and `/contribute` (opt-in anonymous test summaries), Postgres, Docker, deployed on Render's free tier via [render.yaml](render.yaml). |
| [ml](ml) | Correction model (robust median ratio + season + dust anomaly), walk-forward MAPE, MLflow tracking/registry and a drift check. |
| [docs](docs) | `privacy.html` (privacy policy, one entry per allowlist field) and the GitHub Pages index. |
| [.github/workflows](.github/workflows) | `ci.yml`: lint and tests for every part, Docker smoke test, signed release APKs of both builds and the GitHub Release. `forecast.yml`: forecast files every 3 h. |

## Run locally

Flutter 3.50 (stable) and Python 3.12 are needed.

```powershell
# Engine: all CLAUDE.md calculation acceptance tests
cd packages/shams_engine; dart test
```

```powershell
# App: widget acceptance tests, then the family app on a phone or emulator
cd app; flutter test; flutter run --flavor play -t lib/main_play.dart
```

```powershell
# The direct build (installer mode) with your activation public key
cd app; flutter run --flavor direct -t lib/main_direct.dart --dart-define=SHAMS_INSTALLER_PUBKEY=<public key>
```

```powershell
# Backend tests need a Postgres (docker compose starts one on port 5432)
docker compose -f backend/docker-compose.yml up -d db; cd backend; pip install -r requirements-dev.txt; pytest
```

```powershell
# Forecast files for every area, written to site/forecast (uses the free Open-Meteo API)
pip install -r scripts/requirements.txt; python scripts/build_forecast.py --out site
```

```powershell
# ML: synthetic logs come from the engine, then train, evaluate and register in MLflow
cd packages/shams_engine; dart run bin/synth_logs.dart; cd ../../ml; pip install -r requirements-dev.txt; pytest; python -m shams_ml.train
```

After changing anything in `data/`, run `python scripts/sync_assets.py`. CI fails if the app's copy is out of date.

## Deploy

Everything below is free. Steps marked **(you)** need your own accounts or keys.

1. **Forecast files on GitHub Pages.** In the repository settings, *Pages → Source: GitHub Actions*. The [forecast workflow](.github/workflows/forecast.yml) then runs every 3 hours, writes `forecast/{area}.json` and `forecast/index.json` and publishes them with `privacy.html`. Run it once by hand from the *Actions* tab to start.
2. **If the forecast stops.** GitHub turns off scheduled workflows in public repositories after 60 days without activity. The workflow re-enables itself on the 1st and 15th of each month, but if it was already turned off: *Actions → Forecast → Enable workflow*, then *Run workflow*. The app shows the forecast's age, so a stopped pipeline is visible on every phone.
3. **API on Render + Neon (you).** Create a [Neon](https://neon.tech) project and copy its connection string. In [Render](https://render.com), *New → Blueprint*, pick this repository (it reads `render.yaml`), and paste the Neon string as `DATABASE_URL`. Tables are created on start. The free service sleeps after 15 minutes; phones keep contributions queued and retry, so no keep-awake pinger is needed. If the service URL is not `https://shams-api-2e8i.onrender.com`, set the GitHub Actions variable `SHAMS_API` to it.
4. **Signing key (you).** On your own computer:
   `keytool -genkeypair -v -keystore shams-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload`
   Back the file up; losing it means users cannot update. Add four GitHub Actions secrets: `ANDROID_KEYSTORE_B64` (the `.jks` file in base64), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` (`upload`), `ANDROID_KEY_PASSWORD`. Without them CI still builds APKs, but signs them with a throwaway key and labels them `unsigned-for-release`. The application ID `sd.shams.shams` is fixed for good.
5. **Installer activation key (you).** `python scripts/issue_code.py gen-key --out <a folder outside this repo>/installer.pem` prints the public key: set it as the GitHub Actions *variable* `SHAMS_INSTALLER_PUBKEY`. The private key never goes into the repository (the script refuses).
6. **Getting paid for installer codes (you).** Installer mode exists only in the `direct` APK (Google Play would require its own billing). The activation screen has *"I don't have a code yet: buy one"*.

   **Main way: card payment in the app (Polar).** [Polar](https://polar.sh) is a merchant of record: it sells the code on its own hosted checkout page, handles tax worldwide and pays you out (Turkey included, through Stripe Connect Express to a bank account in your name and country). The installer picks a plan, types the name to print on their reports and taps *Pay by card*; the API signs a code when Polar confirms the payment, and the app activates itself. Card details never touch Shams. Set up once, first in the **sandbox** (sandbox.polar.sh, fake money):
   1. Create an organization. Under **Products**, add one one-time product per plan (e.g. "Shams installer mode: 1 year", 25 USD) and copy each product ID.
   2. **Settings → Developers → New token** with scopes `checkouts:read` and `checkouts:write`. Copy it.
   3. **Settings → Webhooks → Add endpoint**: URL `https://shams-api-2e8i.onrender.com/payments/webhook`, format *Raw*, events `order.paid` and `checkout.updated`. Copy its secret (`whsec_…`).
   4. In Render → shams-api → Environment set `POLAR_ACCESS_TOKEN`, `POLAR_WEBHOOK_SECRET`, `POLAR_SERVER=sandbox`, `SHAMS_INSTALLER_PRIVATE_KEY` (the whole text of `installer.pem`) and `SHAMS_PLANS`, e.g. `[{"id":"y1","label":"1 year","days":365,"amount":2500,"currency":"usd","product":"<product ID>"}]` (amount in cents, the same price as in Polar).
   5. Pay in the app with test card `4242 4242 4242 4242`. Then repeat steps 1–4 on polar.sh (production: set up the payout account, which needs identity checks) and set `POLAR_SERVER=production`. **Production payments stay closed until `OPENMETEO_COMMERCIAL_CONFIRMED=yes`** (step 8 first).

   **Other way: Bankak or bank transfer.** Shown under the card option, and on its own when the card service is unreachable. It shows your prices and accounts and opens WhatsApp with the installer's report name, ready for the receipt. Set three GitHub Actions *variables* (parts separated by `|`):
   - `SHAMS_PAY_PRICES`, for example `1 year: 60,000 SDG|6 months: 35,000 SDG`
   - `SHAMS_PAY_METHODS`, for example `Bankak (Bank of Khartoum): account 1234567, name …|Fawry: …`
   - `SHAMS_PAY_WHATSAPP`, for example `+249912345678`

   When a receipt arrives, check the transfer in your bank app, then run
   `python scripts/issue_code.py issue --key <…>/installer.pem --name "Installer name" --days 365 --paid --commercial-plan-confirmed --amount "60,000 SDG" --reference "<transfer no.>" --ledger <…>/sales.csv`
   and paste its reply into WhatsApp. `--paid` refuses to run without `--commercial-plan-confirmed` (step 8 first); use `--free` for test codes.
7. **Release.** Push a tag such as `v1.1.0`. CI builds both APKs, checks each is under 30 MB and attaches them to a GitHub Release (it refuses throwaway-signed APKs).
8. **Commercial Open-Meteo plan.** Before the first paid installer code or paid report, buy an Open-Meteo plan that covers forecast, Air Quality and the history used for `aod_normal.csv`, and add its key as the GitHub Actions secret `OPENMETEO_API_KEY`. The forecast workflow then calls the customer API domains with the key; without it, the free domains.
9. **Quality reports.** Each quarter: set `DATABASE_URL` to the Neon string, then `python scripts/quality_report.py --quarter 2026Q4`. A cell needs at least 20 tests from at least 10 install IDs, otherwise it shows "not enough data".

## How the pieces fit

- **Offline first.** The app ships `areas.csv` and 36 NASA POWER climatology files, so every screen works with no network.
- **Online.** The app downloads its area's `forecast/{area}.json` from GitHub Pages and caches it with its `generated_at` time. If Pages cannot be reached, Home shows the cached forecast and its age; with nothing cached it shows *"Offline estimate (no forecast)"*.
- **Phones never call Open-Meteo.** The forecast workflow fetches all 36 areas in batched requests every 3 hours (about 180 billed calls per run, far below the 10,000 a day of the free tier).
- **Attribution.** "Weather data by Open-Meteo.com (CC BY 4.0)" appears on every screen that shows forecast data.
- **Privacy.** There is no account and no GPS; the user picks an area from a list. Everything is stored on the phone in SQLite. The only upload is the opt-in anonymous battery-test summary listed in [privacy.html](docs/privacy.html); a phone that has ever activated installer mode can never send one. The API keeps no IP addresses and has no access log.
- **Installer mode** (direct build only) is unlocked offline by an Ed25519-signed code. Reports list every check with verdicts fixed by the app; the QR code a family scans holds only the system, never the installer's name or ID.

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

- **Not yet tried on a real phone.** CI builds release APKs; this repo was developed without an Android SDK. On-device OCR (ML Kit), the camera QR scanner, the compass, text-to-speech, sharing, PDF export and notifications have only been exercised through test fakes.
- **Anomaly rule for identical results.** The allowlist has no load or duration fields, so the server matches identical capacity ratio, chemistry, bank voltage and label Wh (same city, same week) instead of "identical ratio, load and duration".
- **Approximate results.** Battery-test results are ±10–15%. Every "how was this calculated?" view lists its assumptions.
- **Warnings only.** The app never gives wiring or installation steps. Every safety warning ends with "Ask a qualified technician."
