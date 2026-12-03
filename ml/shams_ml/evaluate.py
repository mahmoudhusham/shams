"""Walk-forward evaluation, exactly as the phone would run it.

For each test day of each held-out household, the correction uses only the
logs *before* that day (the last 60), then corrects the app's prediction.
"""

from __future__ import annotations

import numpy as np
import pandas as pd

from .model import Prior, drift_detected, features, household_correction


def mape(actual: np.ndarray, pred: np.ndarray) -> float:
    m = actual > 0.5
    return float(np.mean(np.abs(pred[m] - actual[m]) / actual[m]) * 100)


def walk_forward(df: pd.DataFrame, prior: Prior, window: int = 60, step: int = 1) -> pd.DataFrame:
    f = features(df).sort_values(["household", "date"])
    rows = []
    for hh, g in f.groupby("household"):
        g = g.reset_index(drop=True)
        for i in range(0, len(g), step):
            hist = g.iloc[max(0, i - window) : i]
            today = g.iloc[i]
            corr = household_correction(hist, prior, today["doy"])
            shape = float(prior.predict(today["doy"], today["delta_aod"]) / prior.predict(today["doy"], 0.0))
            rows.append(
                {
                    "household": hh,
                    "date": today["date"],
                    "n_logs": len(hist),
                    "actual": today["actual_kwh"],
                    "baseline": today["predicted_kwh"],
                    "corrected": today["predicted_kwh"] * corr * shape,
                }
            )
    return pd.DataFrame(rows)


def report(wf: pd.DataFrame) -> dict[str, float]:
    a = wf["actual"].to_numpy()
    warm = wf["n_logs"] >= 14
    return {
        "mape_baseline": mape(a, wf["baseline"].to_numpy()),
        "mape_corrected": mape(a, wf["corrected"].to_numpy()),
        "mape_baseline_warm": mape(a[warm], wf.loc[warm, "baseline"].to_numpy()),
        "mape_corrected_warm": mape(a[warm], wf.loc[warm, "corrected"].to_numpy()),
        "n_days": float(len(wf)),
    }


def drift_eval(df: pd.DataFrame, true_drop: float = 0.12) -> dict[str, float]:
    """Does the drift alarm fire after real dirt build-ups/storms?

    A "true event" = dirt the app did NOT model: true / estimated cleanliness
    fell by more than `true_drop` versus the week before. (Storm dirt the app
    already models does not move the actual/predicted ratio, so it is not an
    event the alarm should catch.) Evaluated every 3rd household-day.
    """
    f = features(df).sort_values(["household", "date"])
    f["date"] = pd.to_datetime(f["date"])
    tp = fp = fn = tn = 0
    for _, g in f.groupby("household"):
        s = pd.Series(g["ratio"].to_numpy(), index=pd.DatetimeIndex(g["date"]))
        tc = pd.Series((g["true_cleanliness"] / g["est_cleanliness"]).to_numpy(), index=s.index)
        for day in s.index[28::3]:
            window = s[(s.index <= day) & (s.index > day - pd.Timedelta(days=28))]
            alarm = drift_detected(window)
            past = tc[(tc.index <= day) & (tc.index > day - pd.Timedelta(days=7))]
            event = (tc[(tc.index <= day - pd.Timedelta(days=7))].tail(5).median() - past.median()) > true_drop
            tp += alarm and event
            fp += alarm and not event
            fn += (not alarm) and event
            tn += (not alarm) and not event
    precision = tp / (tp + fp) if tp + fp else float("nan")
    recall = tp / (tp + fn) if tp + fn else float("nan")
    return {"drift_precision": precision, "drift_recall": recall, "drift_alarms": float(tp + fp)}
