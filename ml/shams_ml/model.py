"""Robust correction model (pure numpy, mirrors correction.dart).

ratio = actual_kwh / predicted_kwh
prior(day, ΔAOD) = intercept + a·cos(2π·doy/365) + b·sin(2π·doy/365) + d·max(0, ΔAOD)

Global prior: household medians give the intercept; a robust (Huber, IRLS)
regression of the household-normalised ratio on season and dust anomaly gives
a, b, d. A positive d means the app's dust slope (0.35) is too strong.

Per household (on the phone): shrink the median of the prior-adjusted
ratios toward the prior, weight n / (n + 5), clamp to [0.5, 1.3].
"""

from __future__ import annotations

from dataclasses import asdict, dataclass

import numpy as np
import pandas as pd

MIN_LOGS = 5
CLAMP = (0.5, 1.3)


@dataclass(frozen=True)
class Prior:
    intercept: float = 1.0
    seasonal_cos: float = 0.0
    seasonal_sin: float = 0.0
    dust_coef: float = 0.0

    def predict(self, doy: np.ndarray | float, delta_aod: np.ndarray | float) -> np.ndarray:
        a = 2 * np.pi * np.asarray(doy, dtype=float) / 365
        return (
            self.intercept
            + self.seasonal_cos * np.cos(a)
            + self.seasonal_sin * np.sin(a)
            + self.dust_coef * np.maximum(0.0, np.asarray(delta_aod, dtype=float))
        )

    def to_dict(self) -> dict:
        return asdict(self)


def features(df: pd.DataFrame) -> pd.DataFrame:
    out = df.copy()
    d = pd.to_datetime(out["date"])
    out["doy"] = d.dt.day_of_year
    out["ratio"] = out["actual_kwh"] / out["predicted_kwh"]
    return out[(out["predicted_kwh"] > 0.2) & (out["actual_kwh"] >= 0)]


def huber_irls(X: np.ndarray, y: np.ndarray, delta: float = 0.05, iters: int = 50) -> np.ndarray:
    """Huber regression by iteratively re-weighted least squares."""
    beta = np.linalg.lstsq(X, y, rcond=None)[0]
    for _ in range(iters):
        r = y - X @ beta
        w = np.where(np.abs(r) <= delta, 1.0, delta / np.maximum(np.abs(r), 1e-12))
        sw = np.sqrt(w)
        new = np.linalg.lstsq(X * sw[:, None], y * sw, rcond=None)[0]
        if np.allclose(new, beta, atol=1e-8):
            break
        beta = new
    return beta


def fit_prior(df: pd.DataFrame) -> Prior:
    f = features(df)
    med = f.groupby("household")["ratio"].transform("median")
    intercept = float(f.groupby("household")["ratio"].median().median())
    a = 2 * np.pi * f["doy"].to_numpy() / 365
    X = np.column_stack([np.ones(len(f)), np.cos(a), np.sin(a), np.maximum(0.0, f["delta_aod"].to_numpy())])
    y = (f["ratio"] / med).to_numpy()
    b = huber_irls(X, y)
    # Scale the shape terms to the intercept (prior is additive in ratio units).
    return Prior(
        intercept=intercept,
        seasonal_cos=float(b[1] * intercept),
        seasonal_sin=float(b[2] * intercept),
        dust_coef=float(b[3] * intercept),
    )


def household_correction(logs: pd.DataFrame, prior: Prior, on_doy: float, min_logs: int = MIN_LOGS) -> float:
    """Exact port of householdCorrection() in correction.dart."""
    p = float(prior.predict(on_doy, 0.0))
    valid = logs[(logs["predicted_kwh"] > 0.2) & (logs["actual_kwh"] >= 0)]
    if valid.empty:
        return float(np.clip(p, *CLAMP))
    adj = prior.predict(valid["doy"].to_numpy(), valid["delta_aod"].to_numpy()) / p
    ratios = (valid["actual_kwh"] / valid["predicted_kwh"]).to_numpy() / adj
    med = float(np.median(ratios))
    w = len(valid) / (len(valid) + min_logs)
    return float(np.clip(w * med + (1 - w) * p, *CLAMP))


def drift_detected(ratios_by_day: pd.Series, drop: float = 0.15) -> bool:
    """Port of driftDetected(): 7-day median vs the 21 days before."""
    s = ratios_by_day.sort_index()
    if len(s) < 10:
        return False
    last = s.index.max()
    age = (last - s.index).days
    recent = s[age < 7]
    before = s[(age >= 7) & (age < 28)]
    if len(recent) < 3 or len(before) < 5:
        return False
    mb = float(before.median())
    return mb > 0 and (mb - float(recent.median())) / mb > drop
