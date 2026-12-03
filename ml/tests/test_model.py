from __future__ import annotations

import json

import numpy as np
import pandas as pd
import pytest

from shams_ml.evaluate import mape, report, walk_forward
from shams_ml.model import Prior, drift_detected, features, fit_prior, household_correction
from shams_ml.train import export, run


def make_logs(n_house: int = 12, days: int = 240, dust_slope_err: float = 0.05, seed: int = 1) -> pd.DataFrame:
    """Small synthetic set with a known truth (household factor, dust residual)."""
    rng = np.random.default_rng(seed)
    rows = []
    for h in range(n_house):
        k = 0.8 + 0.2 * rng.random()
        for d in range(days):
            date = pd.Timestamp("2025-01-01") + pd.Timedelta(days=d)
            daod = 1.5 if rng.random() < 0.05 else 0.1 * rng.standard_normal()
            pred = 8 + rng.random()
            act = pred * k * (1 + dust_slope_err * max(0.0, daod)) * (1 + 0.02 * rng.standard_normal())
            rows.append(
                {
                    "household": f"h{h}",
                    "date": date.strftime("%Y-%m-%d"),
                    "predicted_kwh": pred,
                    "actual_kwh": round(act, 1),
                    "delta_aod": daod,
                    "est_cleanliness": 1.0,
                    "true_cleanliness": 1.0,
                    "synthetic": 1,
                }
            )
    return pd.DataFrame(rows)


def test_prior_recovers_household_level_and_dust_residual():
    df = make_logs()
    p = fit_prior(df)
    true_k = df.groupby("household").apply(lambda g: (g.actual_kwh / g.predicted_kwh).median(), include_groups=False)
    assert p.intercept == pytest.approx(true_k.median(), abs=0.02)
    # app slope too strong by 0.05 → positive dust coefficient ≈ 0.05·k
    assert p.dust_coef == pytest.approx(0.05 * p.intercept, abs=0.02)
    assert abs(p.seasonal_cos) < 0.02 and abs(p.seasonal_sin) < 0.02


def test_household_correction_matches_dart():
    # Same case as engine_test.dart: 13 logs at ratio 0.95, neutral prior, shrink n/(n+5).
    logs = pd.DataFrame(
        {
            "date": pd.date_range("2026-03-01", periods=13).strftime("%Y-%m-%d"),
            "predicted_kwh": [8.0] * 13,
            "actual_kwh": [8.0 * 0.95] * 13,
            "delta_aod": [0.0] * 13,
        }
    )
    f = features(logs)
    k = household_correction(f, Prior(), on_doy=73)
    assert k == pytest.approx(0.95 * 13 / 18 + 1.0 * 5 / 18, abs=1e-9)
    assert household_correction(f.iloc[:0], Prior(), on_doy=73) == 1.0
    assert household_correction(f.assign(actual_kwh=0.0), Prior(), 73) == 0.5  # clamp


def test_drift_matches_dart():
    idx = pd.date_range("2026-03-01", periods=20)
    ratios = pd.Series([0.95 if i < 13 else 0.7 for i in range(20)], index=idx)
    assert drift_detected(ratios)
    assert not drift_detected(ratios.iloc[:13])


def test_walk_forward_improves_on_baseline():
    df = make_logs(n_house=6, days=120)
    wf = walk_forward(df, fit_prior(df), step=2)
    r = report(wf)
    assert r["mape_corrected"] < r["mape_baseline"]
    assert r["mape_corrected_warm"] < 6


def test_mape():
    assert mape(np.array([10.0, 0.1]), np.array([11.0, 5.0])) == pytest.approx(10.0)


def test_train_and_export_refuses_synthetic_publish(tmp_path, monkeypatch):
    csv = tmp_path / "logs.csv"
    make_logs(n_house=8, days=60).to_csv(csv, index=False)
    r = run(csv, use_mlflow=False, step=5)
    assert r["trained_on"] == "synthetic"
    assert set(r["prior"]) == {"intercept", "seasonal_cos", "seasonal_sin", "dust_coef"}
    import shams_ml.train as t

    monkeypatch.setattr(t, "ML_DIR", tmp_path)
    monkeypatch.setattr(t, "ROOT", tmp_path)
    paths = export(r, publish=False, allow_synthetic=False)
    assert json.loads(paths[0].read_text())["trained_on"] == "synthetic"
    with pytest.raises(SystemExit):
        export(r, publish=True, allow_synthetic=False)
    assert not (tmp_path / "data" / "correction_prior.json").exists()


def test_prior_json_keys_match_dart_reader():
    # CorrectionPrior.fromJson reads exactly these keys.
    assert set(Prior().to_dict()) == {"intercept", "seasonal_cos", "seasonal_sin", "dust_coef"}
