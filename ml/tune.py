"""Pick the learned model's two settings on campaigns that are NOT used for the results.

The reported campaigns use random streams 10000-10029 (experiment.py); tuning
uses streams 100-119, so the settings are not fitted to the reported runs.

  python3 ml/tune.py
"""
from __future__ import annotations

from pathlib import Path

import numpy as np

import experiment as E
from strategies import LearnedTS

HERE = Path(__file__).resolve().parent


def score(make, names, by_arm, reps=range(100, 120), budget=60):
    curves = []
    for r in reps:
        rng = np.random.default_rng(r)
        curve, _ = E.campaign(make(rng), names, by_arm, budget, rng)
        curves.append(curve)
    return np.array(curves)


def main() -> None:
    universe, _, by_arm, _ = E.load_cache(HERE / "data" / "cache.jsonl.gz")
    names, feats, _ = E.build_arms()
    rows = []
    for prior_var in (0.5, 1.0, 2.0, 4.0):
        for warmup in (2, 4):
            c = score(lambda rng: LearnedTS(feats, 0, rng, n_bins=len(universe),
                                            prior_var=prior_var, warmup=warmup), names, by_arm)
            rows.append((c.mean(), prior_var, warmup, c[:, 9].mean()))
            print(f"prior_var={prior_var:<4} warmup={warmup}  mean coverage over 60 sims={c.mean():.4f}  @10={c[:, 9].mean():.3f}")
    best = max(rows)
    print(f"best: prior_var={best[1]} warmup={best[2]}")


if __name__ == "__main__":
    main()
