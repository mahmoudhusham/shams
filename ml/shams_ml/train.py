"""Train, evaluate, log to MLflow, register and export the global prior.

    python -m shams_ml.train                    # train + evaluate + MLflow
    python -m shams_ml.train --publish          # also write data/correction_prior.json

The only data today is SYNTHETIC (see packages/shams_engine/bin/synth_logs.dart).
A prior fitted on synthetic logs is never published to the app unless
--allow-synthetic is given; the app then keeps its neutral default prior
(intercept 1, no seasonal or dust term), and per-household correction still
learns from each family's own logs on the phone.
"""

from __future__ import annotations

import argparse
import json
import logging
from datetime import UTC, datetime
from pathlib import Path

import numpy as np
import pandas as pd

from .evaluate import drift_eval, report, walk_forward
from .model import Prior, fit_prior

ML_DIR = Path(__file__).resolve().parents[1]
ROOT = ML_DIR.parent
APP_DUST_SLOPE = 0.35
MODEL_NAME = "shams-correction-prior"

log = logging.getLogger("shams.ml")


def split_households(df: pd.DataFrame, test_frac: float = 0.25, seed: int = 7) -> tuple[pd.DataFrame, pd.DataFrame]:
    hh = np.array(sorted(df["household"].unique()))
    rng = np.random.default_rng(seed)
    test = set(rng.choice(hh, size=max(1, int(len(hh) * test_frac)), replace=False))
    m = df["household"].isin(test)
    return df[~m], df[m]


def run(csv: Path, use_mlflow: bool = True, step: int = 1) -> dict:
    df = pd.read_csv(csv)
    synthetic = bool(df.get("synthetic", pd.Series([0])).astype(int).all())
    train, test = split_households(df)
    prior = fit_prior(train)
    neutral = Prior()
    m_fit = report(walk_forward(test, prior, step=step))
    m_neutral = report(walk_forward(test, neutral, step=step))
    implied_slope = APP_DUST_SLOPE - prior.dust_coef / max(prior.intercept, 1e-6)
    metrics = {
        **{f"{k}": v for k, v in m_fit.items()},
        "mape_corrected_neutral_prior": m_neutral["mape_corrected"],
        "implied_dust_slope": implied_slope,
        **drift_eval(test),
    }
    result = {
        "prior": prior.to_dict(),
        "metrics": metrics,
        "trained_on": "synthetic" if synthetic else "logs",
        "n_households_train": int(train["household"].nunique()),
        "n_households_test": int(test["household"].nunique()),
        "n_rows": int(len(df)),
        "created_at": datetime.now(UTC).isoformat(),
    }
    if use_mlflow:
        result["mlflow"] = log_mlflow(result, csv)
    return result


def log_mlflow(result: dict, csv: Path) -> dict | None:
    try:
        import mlflow
        import mlflow.pyfunc
    except ImportError:
        log.warning("mlflow not installed; skipping tracking")
        return None
    import os

    mlflow.set_tracking_uri(os.environ.get("MLFLOW_TRACKING_URI", f"sqlite:///{(ML_DIR / 'mlflow.db').as_posix()}"))
    mlflow.set_experiment("shams-correction")

    class PriorModel(mlflow.pyfunc.PythonModel):
        def predict(self, context, model_input, params=None):  # noqa: ARG002
            p = Prior(**result["prior"])
            return p.predict(model_input["doy"].to_numpy(), model_input["delta_aod"].to_numpy())

    with mlflow.start_run(run_name=f"prior-{result['trained_on']}") as run:
        mlflow.set_tags({"trained_on": result["trained_on"], "data": csv.name})
        mlflow.log_params({**result["prior"], "n_households_train": result["n_households_train"]})
        mlflow.log_metrics({k: float(v) for k, v in result["metrics"].items() if np.isfinite(v)})
        mlflow.log_dict(result["prior"], "correction_prior.json")
        info = mlflow.pyfunc.log_model(
            name="prior",
            python_model=PriorModel(),
            input_example=pd.DataFrame({"doy": [1.0, 180.0], "delta_aod": [0.0, 1.2]}),
            registered_model_name=MODEL_NAME,
        )
        return {"run_id": run.info.run_id, "model_uri": info.model_uri, "registered_model": MODEL_NAME}


def export(result: dict, publish: bool, allow_synthetic: bool) -> list[Path]:
    payload = {**result["prior"], "trained_on": result["trained_on"], "metrics": result["metrics"]}
    out = [ML_DIR / "artifacts" / "correction_prior.json"]
    if publish:
        if result["trained_on"] == "synthetic" and not allow_synthetic:
            raise SystemExit("refusing to publish a prior trained on synthetic logs (use --allow-synthetic)")
        out.append(ROOT / "data" / "correction_prior.json")
    for p in out:
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    return out


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data", type=Path, default=ML_DIR / "data" / "synthetic_logs.csv")
    ap.add_argument("--no-mlflow", action="store_true")
    ap.add_argument("--publish", action="store_true")
    ap.add_argument("--allow-synthetic", action="store_true")
    ap.add_argument("--step", type=int, default=1, help="evaluate every Nth day (speed)")
    a = ap.parse_args()
    r = run(a.data, use_mlflow=not a.no_mlflow, step=a.step)
    paths = export(r, a.publish, a.allow_synthetic)
    print(json.dumps({k: v for k, v in r.items() if k != "created_at"}, indent=2))
    print("wrote", *[str(p) for p in paths])


if __name__ == "__main__":
    main()
