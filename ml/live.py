"""Closed-loop run against the real simulator (no cache).

Each step the strategy picks an arm, the arm is simulated with a fresh seed
(never used in the cache), the coverage file is read back, and the model is
updated. This checks that the replay results hold when the loop is live.

  python3 ml/live.py --budget 40 --batch 4
"""
from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np

from experiment import build_arms, load_cache
from knobs import DEFAULT_ARM, DEFAULT_PLUSARGS, KNOBS, grid_arms, plusargs
from sim import run_many
from strategies import DefaultRandom, LearnedTS, RandomKnobs

HERE = Path(__file__).resolve().parent


def arm_plusargs(index: int) -> list[str]:
    return DEFAULT_PLUSARGS if index == 0 else plusargs(grid_arms()[index - 1])


def live_campaign(strategy, universe, budget, batch, txns, seed_base):
    """Simulate `batch` picks at a time (parallel), update, repeat."""
    index = {b: i for i, b in enumerate(universe)}
    covered = np.zeros(len(universe), dtype=bool)
    curve, picks, seed = [], [], seed_base
    while len(curve) < budget:
        # within a batch, pick sequentially against a copy of 'covered' so picks differ
        chosen = []
        for _ in range(min(batch, budget - len(curve))):
            chosen.append(strategy.choose(covered))
        jobs = []
        for arm in chosen:
            seed += 1
            jobs.append((arm_plusargs(arm), seed))
        results = run_many(jobs, txns, workers=len(jobs))
        for arm, res in zip(chosen, results):
            if not res["passed"]:
                raise RuntimeError(f"simulation failed for arm {arm}")
            hit = np.zeros(len(universe), dtype=bool)
            hit[[index[b] for b, c in res["bins"].items() if c > 0 and b in index]] = True
            new = int(np.sum(hit & ~covered))
            covered |= hit
            strategy.update(arm, hit, new)
            curve.append(float(covered.mean()))
            picks.append(arm)
    return curve, picks


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--budget", type=int, default=40)
    ap.add_argument("--batch", type=int, default=4, help="simulations per model update")
    ap.add_argument("--txns", type=int, default=25)
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--prior-var", type=float, default=1.0)
    ap.add_argument("--warmup", type=int, default=2)
    args = ap.parse_args()

    universe, _, _, _ = load_cache(HERE / "data" / "cache.jsonl.gz")
    arm_names, feats, feature_names = build_arms()
    out = {}
    for rep in range(args.reps):
        for name, make in [("default random", lambda r: DefaultRandom(feats, 0, r)),
                           ("random knobs", lambda r: RandomKnobs(feats, 0, r)),
                           ("learned model (ours)", lambda r: LearnedTS(feats, 0, r, n_bins=len(universe),
                                                                         prior_var=args.prior_var,
                                                                         warmup=args.warmup))]:
            rng = np.random.default_rng(500 + rep)
            start = time.time()
            curve, picks = live_campaign(make(rng), universe, args.budget, args.batch,
                                         args.txns, seed_base=900_000 + 10_000 * rep)
            out.setdefault(name, []).append({"curve": curve, "picks": [arm_names[p] for p in picks]})
            print(f"rep {rep} {name:22s} @10={curve[9]:.3f} @20={curve[19]:.3f} @{args.budget}={curve[-1]:.3f} "
                  f"({time.time() - start:.0f}s)", flush=True)
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "live.json").write_text(json.dumps(out))


if __name__ == "__main__":
    main()
