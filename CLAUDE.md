# Shams (شمس) — solar helper for Sudanese households

## What this is
An offline-first Android app (Flutter) that helps Sudanese families:
1. check whether a solar system is sized right (before or after buying),
2. find out whether a battery or panel delivers what its label claims,
3. plan each night: "with today's sun and your battery, you can run X for Y hours".

It also has a paid **installer mode** (professional reports for solar installers) and an **opt-in anonymous data share** that lets battery-quality statistics be reported to aid organisations. The family app is always free and independent: no seller ever controls a verdict.

Build the whole app in one pass. "Done" = every acceptance test at the end passes.

## Stack
- **App:** Flutter (Android first). On-device storage: SQLite via `sqflite` for profiles, panels, batteries, devices, test results, logs and the last cached forecast. Keep the release APK small (target < 30 MB) so it can be shared phone-to-phone by Bluetooth/Xender.
- **Calculation engine:** pure Dart package inside the app (see below).
- **AI on the phone:** Google ML Kit text recognition (on-device, offline) for reading labels.
- **App builds (Flutter flavors):** `play` = family app only, published on Google Play; `direct` = family app + installer mode, distributed as an APK outside Play. Reason: Google Play requires its own billing for paid in-app features, and installer mode is unlocked by a paid code (card payment through Polar inside the `direct` APK, or Bankak).
- **Forecast pipeline:** a scheduled GitHub Actions workflow fetches Open-Meteo every 3 h and publishes static JSON files to GitHub Pages. Phones download these files; no server is involved.
- **Backend:** FastAPI in Docker on Render's free web service, only for `/contribute`, `/health` and installer-code purchase (`/buy`, `/payments/webhook`); database = Neon free Postgres. GitHub Actions for CI.
- **External data:** NASA POWER (climatology), Open-Meteo forecast + Air Quality APIs.
- **ML pipeline:** Python `ml/` package, MLflow for experiment tracking and model registry.
- **Installer activation:** Ed25519-signed activation codes, checked offline in the app with an embedded public key; codes issued by `scripts/issue_code.py` with a private key kept outside the repo (never committed).
- **QR codes:** generate on the installer's phone, scan on the family's phone (on-device, offline).

## Hard rules (never break)
- Every number on screen has a "how was this calculated?" view listing inputs and assumptions.
- Never write "fake", "scam" or a brand/seller name as fraudulent. Wording: "this battery stores much less than its label says". The app never names, ranks or rates sellers or installers. An installer's own name appears only on reports that installer creates.
- Verdict wording is fixed by the app. Nobody can edit or hide a check result, including in installer mode.
- Never give wiring or installation instructions. Safety warnings (over-voltage, overload) end with "ask a qualified technician".
- Works fully offline except the weather forecast and the noon panel check; offline falls back to bundled monthly averages.
- No accounts, no GPS. Nothing personal leaves the phone. The only upload is the opt-in anonymous test summary defined in "Data sharing"; an installer activation code is not an account.
- Show "Weather data by Open-Meteo.com (CC BY 4.0)" wherever forecast data appears (required by Open-Meteo's licence). The forecast workflow publishes cached files so the app never calls Open-Meteo per user. The free tier (non-commercial, <10,000 calls/day) is allowed only while Shams earns nothing. Before the first paid installer code or paid report, switch to an Open-Meteo commercial plan: the forecast workflow reads `OPENMETEO_API_KEY` from GitHub Actions secrets and, when it is set, calls the customer API domain with the key. Confirm the plan covers forecast, Air Quality and the history needed for `aod_normal.csv`.
- Any input the user can't find gets an "I don't know" option that uses a conservative default and marks results "estimate".
- Arabic RTL first, English second; plain Sudanese wording; Western digits for numbers.

## UX principles (from a simulated end-to-end run)
- **Value in under 2 minutes.** First run is a 4-step Quick Start; everything else is optional "improve accuracy" later.
- **Lead with one sentence, details on tap.** e.g. "Tonight your fridge and 2 fans will run until 3:40 am."
- **Picture choices before numbers.** Battery types, panel facing, device lists use pictures/icons; typed numbers only when known.
- **Accuracy meter** on Home ("Your plan is 60% accurate — add your inverter label to improve it"), listing the missing inputs in order of impact.
- **Nothing blocks.** Every field skippable ("I don't know" → conservative default + "estimate" badge). Safety checks that lack inputs say "not checked — ask your technician" instead of silently passing.
- **Sanity ranges** on every number (e.g. panel 50–800 W, battery 7–400 Ah per unit); out-of-range values ask "did you mean…?".
- **Share to WhatsApp** (image + text) for results, battery test and quote check — Sudanese families decide together and talk to technicians on WhatsApp.
- **Night-friendly:** dark mode default after sunset (battery test happens at night); large-text option; Android text-to-speech "read aloud" on every result card.
- **Few notifications:** max 1 per day (storm alert beats others), quiet hours 22:00–07:00 except the battery-test end prompt the user asked for.
- **Several systems:** profiles (e.g. Home, Shop), switch from Home.

## Screens
**Quick Start (first launch, works offline)**
1. **Area** — searchable list of state → city/area (Arabic + English names, bundled `areas.csv`).
2. **Panels** — "How many panels?" (stepper) + "How big is each?" (chips: 300 / 400 / 450 / 550 / 600 W / other / I don't know). Facing: "Point your phone along the panel's slope and tap" (phone compass → south/east/west/flat), or chips; shade chips.
3. **Battery** — picture cards: tubular/flooded in plastic box, gel/AGM black block, lithium box with screen, I don't know. Then size chips (100 / 150 / 200 / 220 Ah, or kWh for lithium) and count. **Optional** questions on the same card (collapsed under "more about your battery"): weight per unit (kg), install month/year, and *Where is the battery kept?* — inside a cool room / hot room or kitchen / on the roof, in a metal shed or in the sun / not sure.
4. **Devices** — start from a template ("typical home": fridge, 2 fans, 5 bulbs, TV, 4 phone chargers) with checkboxes; per device: quantity, time chips (morning / afternoon / evening / night / all day) and an hours slider. Watts are pre-filled and hidden behind "edit watts".
→ **Home/Results** appears immediately with an "estimate" badge.

**Home / Results**
- Top sentence: tonight's plan + battery-empty time.
- Card 1 — Tonight: hourly battery-level chart (sunset → sunrise) with the "runs out at" marker.
- Card 2 — Tomorrow's sun: expected kWh, dust/storm icon, "charge fully today" when a storm is coming.
- Card 3 — Battery health: % of original capacity, months to 80%, "test now" if due.
- Card 4 — Warnings (sizing, safety, panel cleaning).
- **What-if toggles:** tap devices on/off (or fewer fans) and watch the empty time update instantly.
- Footer: "Updated 2 h ago · Weather data by Open-Meteo.com" or "Offline estimate".

**Improve accuracy (optional, any order; each raises the accuracy meter)**
- **Panel label** — photo (on-device OCR pre-fills Pmax, Voc, temp coefficient) or manual; strings ("how many panels connected in a row?" with a picture) — needed only for the over-voltage safety check; panel age.
- **Battery details** — unit V, Ah/kWh, connection (series/parallel/both, with pictures; app computes bank V and Ah), weight, age, location (as above). Validate bank V = inverter battery V; warn on mixed old/new units.
- **Inverter label** — photo/manual: rated W (if label shows kVA and W, use W), surge W, battery V, max PV voltage, max PV W, max solar charge current, idle W (default 35), AC charge current.
- **Grid / generator** — chips: never / a few hours / most of the day, optional hour slots, "does it charge the battery?".
- **Fridge label** — kWh/year if printed (else duty cycle 0.4 Oct–Mar / 0.5 Apr–Sep); motors surge = 3 × running W.

**Battery test** — see Truth checks (including "When a test counts" and "Cutoff check"). UX: pre-test checklist with pictures; one "start" tap; load readings every 30 min are optional (silent notifications; if none, the starting load is used); the user sets an alarm-style "remind me" for the expected end; if the user fell asleep and missed the inverter's low-battery beep, ask "about what time did it switch off?" (inverters often show an event log) or mark the run "inconclusive — please repeat". Result card is shareable.

**Panel check** — noon test (see Truth checks); single screen, one number to enter.

**Quote check** — enter or photograph an installer's offer → recommended vs offered (panels, battery, inverter), safety checks; no prices.

**Daily log (optional)** — one sunset notification "What does your inverter show for today's solar kWh?" → one number field; skipping is fine.

## Calculation engine (pure Dart package, fully unit-tested, no UI code)
Constants (editable in Settings, always shown in "how was this calculated?"):
- `SYSTEM_LOSS = 0.90` (wiring, mismatch, controller) — temperature, panel dirt and dust in the air are modelled separately (see "Dust and sandstorms")
- `INVERTER_EFF = 0.90`
- `DOD_MAX`: lead-acid 0.5, LiFePO4 0.8, unknown 0.5
- facing factor: south 1.0, flat 0.95, east/west 0.85; shade: none 1.0, some 0.8, lots 0.5
- panel ageing: −0.7% per year of age
- cell temperature = air temperature + 25 °C when sun is up (rough NOCT approximation)

### Hourly simulation (core)
For each hour of the next 24 h:
1. PV power (W) = Σ groups[count × Pmax × facing × shade × ageing] × (GTI_hour / 1000) × dust_sky_factor_hour × panel_cleanliness × SYSTEM_LOSS × (1 + tempCoeff × (T_cell − 25)).
   GTI_hour = Open-Meteo hourly `global_tilted_irradiance` (W/m²) with tilt = latitude, azimuth from facing; offline: bundled NASA POWER monthly climatology spread over the day with a clear-sky shape.
2. Clip PV to inverter max PV W and to max solar charge current × bank V + current AC load.
3. Load (W) = Σ devices active this hour (cycling loads × duty) + inverter idle W.
4. Battery energy balance: PV − load/INVERTER_EFF; add grid/generator charging in its hours (AC charge current × bank V); cap at full; stop discharging at DOD_MAX × usable capacity → mark "not enough" hours.
5. Usable capacity = bank V × bank Ah × battery_health (see "Battery ageing"; starts from the battery test result if one exists, else 1.0 adjusted for age).
Outputs: battery % at sunset, hours when the battery runs out, energy short or wasted, and "tonight you can run these devices until HH:MM".

### Instant answers
- Runtime for a chosen set of devices from the current battery % = remaining usable Wh × INVERTER_EFF / (Σ average W + idle W).
- Sizing: needed panel kWp = daily Wh (incl. idle × 24) / (worst-month sun-hours × SYSTEM_LOSS × temperature factor at worst month × 1000); needed bank Wh = night Wh (incl. idle) / (DOD_MAX × INVERTER_EFF).

### Safety checks (warnings, not instructions)
- String Voc at the coldest expected morning (bundled min temperature for area, Voc temp coeff default −0.30%/°C) × panels in series > inverter max PV voltage → STOP warning "can damage the inverter — ask a technician".
- Simultaneous running W > inverter rated W, or largest motor surge + other running W > surge W → overload warning.
- Bank voltage ≠ inverter battery voltage → mismatch warning.
- Solar charge current needed > controller max → "some solar is wasted" note.

## Dust and sandstorms (haboob)
Two separate effects, never merged into one fixed loss:

**1. Dust in the sky (less sunlight reaches the panel)**
- Source: Open-Meteo Air Quality API (CAMS), hourly `aerosol_optical_depth` and `dust`, 5-day forecast, same CC BY 4.0 attribution. The forecast workflow fetches it with the weather forecast.
- To avoid double counting (weather models already include normal haze), use the anomaly: `ΔAOD = AOD_hour − AOD_monthly_normal` (monthly normal per area computed by a backend script from Air Quality API history, stored in `data/aod_normal.csv`).
- Default prior: `dust_sky_factor = clamp(1 − 0.35 × max(0, ΔAOD), 0.5, 1.0)`. The floor of 0.5 reflects published Sudan modelling of up to ~50% irradiance loss in severe dust events. The 0.35 slope is an assumption shown in Settings and refined by the correction model (dust anomaly is one of its features).
- Offline: factor = 1.0, result labelled "dust not checked".

**2. Dust on the panel (soiling)**
- Per-household state `panel_cleanliness` (1.0 = clean).
- Each day: −0.4% (default soiling rate; editable 0.2–1.0%/day; desert field studies report roughly 0.2–0.5%/day).
- Dust storm day (forecast or observed daily max `dust` above `DUST_STORM_THRESHOLD`, default 500 µg/m³, editable): extra −15% (literature: a single storm can cut output ~20%).
- Rain day (> 5 mm, from forecast/observed precipitation): recover half of the lost cleanliness.
- User taps "I cleaned my panels" → reset to 1.0 (stored with date).
- Learned correction: when daily logs exist, the observed actual/predicted ratio updates the cleanliness estimate (simple 1-D Kalman filter: process = soiling model, measurement = log ratio after removing sky-dust and temperature effects).
- Prompts: "clean your panels" when cleanliness < 0.90, or the morning after a storm ends. Show expected gain: "cleaning should give about X Wh more per day".

**Storm alerts (push when online, shown on Results)**
- Day before a forecast storm: "Dust storm expected tomorrow: charge the battery fully today, expect about N% less solar, clean panels after it passes."
- Forecast wind gusts > 60 km/h (Open-Meteo `wind_gusts_10m`): "Strong winds expected — make sure panel mounts are secure (ask a technician)." No mounting instructions.

## Battery ageing
`battery_health` = fraction of original capacity remaining (1.0 new). End of life = 0.80 (standard convention).

Inputs: chemistry, install date (or age), rated cycle life at its stated depth of discharge (from datasheet; defaults: lead-acid/gel/AGM 500 cycles at 50% DoD, LiFePO4 3,500 cycles at 80% DoD), design (calendar) life at 25 °C (defaults: sealed lead-acid 10 years, flooded 12, LiFePO4 15), optional battery location (inside a cool room / hot room or kitchen / roof, metal shed or in the sun / not sure) → battery temperature = area monthly mean air temperature + offset (0 / +5 / +10 / +5 °C; "not sure" and skipped use +5 and show "estimate").

Model (life-fraction accumulation, recalculated daily):
- Temperature factor: lead-acid calendar life halves for every 8 °C above 25 °C (standard rule of thumb); LiFePO4 uses a milder default (halves per 15 °C), shown as an assumption.
- Cycle use: equivalent full cycles per day = daily battery discharge Wh (from the hourly simulation) ÷ usable Wh; life used per day = cycles ÷ rated cycle life (adjusted to the actual depth of discharge with a simple DoD scaling table in `data/chemistry.csv`).
- Calendar use: life used per day = 1 ÷ (calendar life ÷ temperature factor × 365).
- `life_used` = Σ cycle use + Σ calendar use since install.
- Predicted health = 1 − 0.2 × life_used (linear to 80% at life_used = 1; continues below with a warning).
- **Measurements win:** after each battery test that is not "early", set health = measured ratio and continue the model from there. Prompt a re-test every 6 months, or when predicted health dropped > 0.10 since the last test.
- Warnings: lead-acid that hasn't reached full charge for 7+ days in the simulation → "your battery rarely reaches full charge; this shortens its life".
- Results screen: "Your battery has about X% of its original capacity. At this rate it reaches 80% in about N months." (Budget planning; no prices.)

## Truth checks
### Battery — label & weight (instant)
- Label consistency: V × Ah vs any printed Wh/kWh (±5%).
- Physical-plausibility check (no brand data needed): implied Wh/kg = label Wh ÷ weight. Lead-acid/gel/AGM above 45 Wh/kg or LiFePO4 above 170 Wh/kg → "the label claims more energy than this weight can physically hold". Reference ranges: lead-acid ~30–40 Wh/kg, LiFePO4 ~90–160 Wh/kg.

### Battery — one-night test (real capacity)
Designed to avoid voltage-chart guesswork (published resting-voltage charts disagree):
- Preconditions (checklist): battery fully charged today (charging finished, not just "100%" flashing), after sunset, grid/generator disconnected or inverter set to battery-only so nothing charges the battery, no cycling loads if possible.
- User switches on a steady load; suggested size so the target is reached in ~6–8 h (≈ bank Wh × target ÷ 7 h). Enter load W as shown on the inverter screen (best) or from a plug-in watt meter; fallback: sum of device label watts (marked "low accuracy").
- App runs a timer, optionally asks for the displayed load W every 30 min (time-weighted average; skipped readings repeat the last value), and tracks delivered battery-side Wh = Σ(W × Δt) ÷ INVERTER_EFF.
- Target: lead-acid 70% of label Wh; LiFePO4 80%.
- Outcomes:
  - Target reached without low-battery alarm/cutoff → "consistent with label" (capacity ratio ≥ target).
  - Alarm/cutoff before target → capacity ratio ≈ delivered Wh ÷ (0.9 × label Wh) (alarm assumed at ~90% discharge, shown as an assumption). Ratio < 0.6 → "stores much less than its label says"; 0.6–target → "worn or optimistic label".
- Warnings: deep discharge stresses lead-acid — do this test rarely, recharge fully the next day. Results are approximate (±10–15%).
- The ratio is saved and used in every later calculation, unless the test is marked "early" (see below).

**When a test counts (timing rule)**
- The battery one-night test exists only in family mode; installer mode cannot run it.
- Day counter: if the system was set up from an installer QR code, count from the moment of import and ignore any typed install date. If the family entered the system themselves, use their typed install date (or the date the battery was first added if none was typed).
- Earliest valid test: LiFePO4 2 days; lead-acid/gel/AGM 14 days (new lead-acid batteries often deliver less than full capacity for their first few cycles, so an earlier test could wrongly fail a good battery).
- Earlier tests are allowed but labelled "early result: test again from <date>". They do not replace battery_health and are never shared.

**Cutoff check (does not depend on installer settings)**
The test assumes the inverter's low-battery alarm goes off at about 90% discharge. An installer can change that setting once at installation, so the app checks it from a measurement, not the setting:
- Optional field at the end: "What battery voltage did the inverter show when it switched off?" (picture of where it appears on common screens; "my inverter doesn't show it" option).
- Convert to per-12 V block (lead-acid) or per cell (LiFePO4) using the bank voltage. Bands (assumptions, in `data/chemistry.csv`, shown in "how was this calculated?"):
  - lead-acid/gel/AGM: below 10.0 V per 12 V block → "cutoff set unusually low: this result may look better than the battery really is" (also warn: deep discharge damages lead-acid, ask a technician); above 11.4 V → "cutoff set high: this result may look worse than the battery really is"; otherwise normal.
  - LiFePO4: below 2.6 V per cell → low; above 3.1 V per cell → high; otherwise normal.
- Not entered → "cutoff not checked". The result still counts for this household, but only tests with a normal cutoff can be shared (see "Data sharing").
- Residual risk (documented, not solved): a user can type a false switch-off time. Shared statistics use medians and the anomaly rules in "Data sharing" to limit the effect.

### Panels — noon check (needs internet)
- Between 11:00 and 14:00, clear sky, battery not full (so the controller isn't throttling). User enters PV input W shown on the inverter.
- App uses the current hour's GTI and air temperature from the latest forecast file (at most about 3 h old; its age is shown), predicts PV W for the user's array, shows ratio actual/predicted.
- Ratio < 0.7 → suggest cleaning panels and checking shade; if still low after cleaning → "panels produce much less than their labels".

## Installer mode (paid)
For solar installers. Only in the `direct` build (never in the Google Play build). Unlocked by an activation code; everything works offline.
- **Activation:** the installer pays by card inside the `direct` app through Polar (polar.sh, merchant of record, hosted checkout, pays out worldwide including Turkey; card details never reach Shams): the API signs the code when Polar confirms payment and the app activates itself. Bankak / bank transfer stays as the alternative, with the receipt sent on WhatsApp and the code made by `scripts/issue_code.py`. Live card payments stay closed until the Open-Meteo commercial plan is confirmed. Either way the code contains a random installer ID, the name to print on that installer's reports, and an expiry date. The app checks the signature offline. A tampered code is rejected. After expiry, installer mode becomes read-only: old records can be viewed and exported, no new reports. (Changing the phone clock can extend a code; accepted risk.)
- **What it does:**
  - **Quote and sizing report** with the installer's name and logo (logo picked from the gallery), using the same engine and checks as the family app.
  - **Handover report:** system details, label-consistency and weight checks, sizing, every safety check, and the noon panel check if done. Every check appears, including "not checked"; the installer cannot remove sections or edit verdicts. Shareable as image/PDF on WhatsApp. Includes a QR code.
  - **QR setup for the family:** the QR holds the system profile (panels, strings, battery, inverter, devices). The family scans it in Shams and Quick Start is pre-filled, marked "entered by your installer: check against the labels", fully editable. The family's phone stores no installer name or ID.
  - **Customer list:** stored only on the installer's phone (name and phone number optional), never uploaded; export/import as a file for backup.
  - **Reminders:** per customer, from the ageing and soiling models run on climatology: "battery near 80%", "panels likely dusty after a storm". Combined into the daily notification limit.
- **What it cannot do:** run the one-night battery test, contribute shared data, or see any family's later results.

## Data sharing (opt-in, anonymous)
- **Off by default.** Asked once, after the first completed battery test: "Share anonymous test results to help map battery quality in Sudan?" with a preview of exactly what is sent. Can be turned off in Settings at any time.
- **Never on a phone that has ever activated installer mode.**
- **Only valid tests are sent:** not "early", cutoff check "normal", load source inverter screen or watt meter (not label watts).
- **Payload (allowlist, nothing else):** random install ID (created at opt-in, reset with it), app version, state and city (Khartoum-state areas map to Khartoum / Omdurman / Bahri; never finer), month and year, chemistry, bank voltage, label Wh rounded to 500 Wh, battery age band (<1 / 1–2 / 2–4 / 4+ years), battery location category, capacity ratio rounded to 0.05, test outcome. Optionally: system kWp rounded to 0.5, sizing status, and which safety warnings fired (yes/no each). No names, phone numbers, brands, sellers, GPS or exact dates.
- **Sending:** queued on the phone and posted to `/contribute` when online.
- **Backend:** must not store IP addresses with contributions (and must not log them next to request bodies).
- **Anomaly rules (applied on the phone and again on the server):**
  - more than 3 tests from one install ID in 30 days → extra tests are not counted;
  - capacity ratio above 1.15 → physically implausible → excluded;
  - 5 or more contributions from different IDs with identical ratio, load and duration in the same city and week → held for manual review.
- **Reports:** `scripts/quality_report.py` builds quarterly tables (state/city × chemistry × quarter: count, median ratio, share below 0.6, share with each safety warning). A cell is shown only with at least 20 tests from at least 10 install IDs, else "not enough data". Medians, not means. Reports are published quarterly, never live. Neighbourhood-level maps are never produced: in a war, a map of who owns valuable equipment is a looting map.

## Deployment (free; must run on a real phone)
Claude Code prepares everything in the repo. Steps marked **(Mahmoud)** need his own accounts, payment or identity and cannot be done by Claude Code.

1. **Repository:** public GitHub repo (Actions is free for public repos). No secrets in the repo: the activation private key, the Android upload key, `key.properties` and any `.env` are git-ignored.
2. **Forecast workflow** (`.github/workflows/forecast.yml`): runs every 3 h and on manual trigger, fetches Open-Meteo, validates the JSON, publishes to GitHub Pages. GitHub disables scheduled workflows in public repos after 60 days without repository activity: add a guard against this (for example a monthly step that re-enables the workflow through the GitHub API) and document the one-click manual re-enable in the README. The app shows forecast age, so a stopped pipeline is visible.
3. **API:** `Dockerfile` + `render.yaml` blueprint; database tables created on start. **(Mahmoud)** create a Render account and a Neon project, and paste Neon's connection string into Render as `DATABASE_URL`.
4. **Android signing:** **(Mahmoud)** generate the upload key on his own computer with `keytool` and keep it backed up; Play App Signing holds the app signing key. Choose the application ID once (e.g. `com.<name>.shams`): it can never change on Play.
5. **Google Play** **(Mahmoud)**:
   - Create a personal Play Console developer account ($25 one-time; identity verification can take several days).
   - Create the app; fill the Arabic and English store listing, content rating, target audience, and Data safety form (optional, anonymous test summaries only; matches the privacy page). Privacy policy URL = `privacy.html` on GitHub Pages, written by Claude Code and listing exactly the allowlist fields.
   - Upload the `play` build (Android App Bundle) to the **internal testing** track and add the instructor's Google account as a tester. He opens the opt-in link and installs Shams from Google Play; internal test builds are usually available within minutes.
   - Public release (production) is not needed for the course. For a new personal account it requires a closed test with at least 12 testers opted in for 14 consecutive days first.
6. **Fallback:** CI attaches signed `play` and `direct` APKs to a GitHub Release, so anyone can install directly. In 2026 this works outside Brazil, Indonesia, Singapore and Thailand; register the app under Android developer verification in Play Console before the global rollout in 2027.
7. **README:** "Install on your phone" (Play test link or APK), "Run locally", "Deploy", and how to re-enable the forecast workflow.

## Data (all bundled or fetched by scripts in `scripts/`)
- `data/areas.csv` — Sudan states/cities/areas with lat/lon (start with all state capitals + ~15 Khartoum-state areas).
- `data/climatology/{area}.json` — NASA POWER climatology (monthly all-sky irradiance on horizontal + air temperature, min temperature) fetched once by `scripts/fetch_power.py` (public API, no auth).
- `data/appliances.csv` — ~40 common Sudanese household devices: name_ar, name_en, default W, type, default duty.
- `data/chemistry.csv` — Wh/kg plausibility limits, DOD_MAX, test targets, earliest valid test day, cutoff voltage bands, default cycle life & DoD, calendar life, temperature-halving °C, DoD scaling per chemistry.
- `data/aod_normal.csv` — monthly normal aerosol optical depth per area (backend script from Open-Meteo Air Quality history).
- Dust forecast: the forecast workflow fetches Open-Meteo Air Quality API (hourly `aerosol_optical_depth`, `dust`) and weather (`precipitation`, `wind_gusts_10m`) with the solar forecast.
- Forecast: the GitHub Actions workflow fetches Open-Meteo forecast (hourly GTI per facing, air temperature, sunrise/sunset) for every area every 3 h (batch several coordinates per request; stay far below 10,000 calls/day) and publishes `forecast/{area}.json` (all facings in one file, with a `generated_at` timestamp) to GitHub Pages; the app downloads its area's file when online and caches the last one with its timestamp.

## Backend
- **Static forecast (GitHub Pages):** `forecast/{area}.json` and `forecast/index.json` (list of areas with `generated_at`). Climatology is bundled in the app, so it is not served.
- **API (FastAPI in Docker, Render free web service):** `/health` and `/contribute` (POST, opt-in anonymous test summaries, schema-validated against the allowlist; unknown fields rejected). Data in Neon free Postgres (connection string from env `DATABASE_URL`; never SQLite on Render, whose disk is wiped on every restart).
- Render's free service sleeps after 15 minutes idle and takes about a minute to wake. The app never waits for it: contributions stay queued and retry later. Do not add a keep-awake pinger.
- CI with GitHub Actions: lint, tests, Docker image build, Flutter tests, and a release build of both flavors.
- App must keep working if any of this is down (use cache, then climatology).

## ML / MLOps
- **Label OCR:** Google ML Kit text recognition (on-device, offline). Parser extracts Pmax/Voc/Isc/V/Ah/Wh/kVA/W with regex + unit normalisation; every value shown for user confirmation; never auto-saved.
- **Correction model:** from daily logs (actual PV kWh vs simulated), fit a per-household correction factor (robust regression: median ratio with seasonal term and the day's dust anomaly as a feature, which also refines the global dust slope across households). Train/evaluate in a `ml/` package, log runs and MAPE to MLflow, register the global prior model. Until real logs exist, generate synthetic logs from the simulator with noise and document that clearly. Monitor drift: if the 7-day ratio drops sharply, prompt "clean your panels?" (dust/haboob).

## Acceptance tests (must all pass)
Worked example — Omdurman, inverter idle 35 W.
- Panels 4 × 550 W south, no shade → 2.2 kWp.
- Battery 2 × 12 V 200 Ah gel in series → 24 V, 4,800 Wh. Inverter 3,000 W / 6,000 W surge / 24 V.
- Devices: fridge 150 W duty 0.4 all day = 1,440 Wh; 2 fans 75 W × 10 h night = 1,500 Wh; 5 LED 9 W × 6 h evening = 270 Wh; TV 80 W × 4 h evening = 320 Wh; 4 chargers 10 W × 2 h = 80 Wh; pump 750 W × 0.5 h morning = 375 Wh. Device total 3,985 Wh; + idle 840 Wh = 4,825 Wh/day.
- Usable battery = 4,800 × 0.5 × 0.9 = 2,160 Wh AC → fridge + 2 fans (60 + 150 + idle 35 = 245 W) ≈ 8.8 h.
- Night need (6 pm–6 am) = 2,685 + 420 idle = 3,105 Wh → "short by 945 Wh".
- Sizing (worst month 5.5 sun-hours; combined factor 0.90 system × 0.89 heat × 0.94 average cleanliness ≈ 0.75): needed ≈ 1.17 kWp (has 2.2 ✓); needed ≈ 288 Ah at 24 V (has 200 ✗).
- Weight check: 41 kg per 12 V 200 Ah gel unit → implied 58.5 Wh/kg > 45 → flag.
- Battery test at 400 W displayed load (444 W battery-side): target 70% = 3,360 Wh → expected ≈ 7.6 h. Alarm at 5.35 h → delivered 2,376 Wh → ratio 0.55 → "stores much less than its label says". Updated: fridge + 2 fans ≈ 4.8 h.
- Safety: 4 panels with Voc 49.5 V all in series at 15 °C morning → string Voc ≈ 204 V (49.5 × 1.03 × 4); vs inverter max PV 145 V → STOP warning; vs 400 V → OK.
- Offline: with no network, results still render from climatology and are labelled "estimate (no forecast)".
- Forecast files unreachable: app shows last cached forecast with its age; nothing cached → climatology, labelled "estimate (no forecast)".
- Soiling: panels cleaned 10 days ago, no rain → cleanliness 0.96; a storm day follows → 0.81; user taps "cleaned" → 1.0; a 6 mm rain day at 0.81 → 0.905.
- Dust in sky: ΔAOD = 1.1 (forecast 1.5 vs normal 0.4) → dust_sky_factor 0.615; ΔAOD 2.0 → 0.5 (floor); ΔAOD < 0 → 1.0.
- Battery ageing: gel bank, hot room in Khartoum (battery ~35 °C), 0.6 equivalent cycles/day, 500-cycle / 10-year defaults → temperature factor 2.38, calendar life ≈ 4.2 years, life used ≈ 0.68 per year → health ≈ 0.86 after 1 year, ≈ 0.73 after 2 years, reaches 0.80 after ≈ 1.5 years. A battery test result of 0.90 at year 1 replaces the predicted 0.86 and the model continues from 0.90.
- UX: a new user completes Quick Start (area, "4 panels × 550 W", gel 2 × 200 Ah, "typical home" template) in ≤ 12 taps and sees tonight's plan with an "estimate" badge, fully offline.
- UX: every field in every screen can be skipped; skipped safety inputs show "not checked — ask your technician", never a pass.
- UX: entering 5,500 W for one panel triggers "did you mean 550 W?".
- UX: toggling one fan off on Home updates the "runs out at" time without leaving the screen.
- Battery location skipped → +5 °C offset and "estimate" shown on the battery health card.
- Hourly simulation: energy conserved (PV in = load out/eff + Δbattery + wasted) within 0.1% for any random input (property test).

Battery-test timing and cutoff:
- Worked-example bank (24 V lead-acid): switch-off voltage 19.6 V (9.8 V per block) → "cutoff set unusually low", plus the deep-discharge warning; 23.2 V (11.6 V per block) → "cutoff set high"; 21.0 V → normal; nothing entered → "cutoff not checked".
- System imported from an installer QR on 1 March with a typed install date two years earlier: a lead-acid test on 5 March is "early result: test again from 15 March", battery_health is unchanged and nothing is shared; a test on 15 March counts. A LiFePO4 bank imported the same day can be tested validly on 3 March.
- Family-entered system with typed install date two years ago: a test is valid immediately.

Installer mode:
- A valid code unlocks installer mode offline; the same code with one character changed is rejected; an expired code leaves old records viewable and exportable but blocks new reports.
- The handover report for the worked example lists every check (weight flag included) and "not checked" for any skipped input. No UI path edits or removes a check result.
- QR round trip: the worked-example system created in installer mode, scanned on a family phone, gives an identical Quick Start marked "entered by your installer", and the family database contains no installer name or ID.
- The battery one-night test is unavailable in installer mode.

Data sharing:
- With sharing off (the default), no request is ever made to `/contribute` (mocked network test).
- The payload schema test fails if any field outside the allowlist is present; an Omdurman neighbourhood is sent as "Omdurman".
- A phone that has ever activated installer mode cannot turn sharing on.
- Early tests, tests with cutoff not "normal", and tests using label watts are not sent.
- Anomaly: a 4th test from one install ID within 30 days is not counted; a ratio of 1.3 is excluded.
- Report: a cell with 19 tests is shown as "not enough data"; 20 tests from 10 IDs are shown with the median.
- Backend: stored contributions and request logs contain no IP address.
- Commercial switch: with `OPENMETEO_API_KEY` set, the forecast workflow calls the customer API domain with the key; without it, the free domain.

Deployment:
- The `play` build has no installer mode: no activation screen, no installer entry in any menu (UI test), and the activation code verifier is not compiled in.
- A forecast workflow run produces a schema-valid `forecast/{area}.json` for every area in `areas.csv`, `generated_at` within 15 minutes of the run, using fewer than 300 Open-Meteo calls.
- API: `/health` returns 200 with the database reachable; a `/contribute` round trip lands in Postgres (CI uses a Postgres service container).
- A contribution sent while the API takes 60 s to wake stays queued; no screen waits on it (mocked delay).
- CI builds signed release APKs of both flavors, each under 30 MB.
- `privacy.html` lists exactly the allowlist fields (test compares it with the schema).
- A fresh install on a real Android phone from the internal-testing link completes Quick Start in airplane mode.
