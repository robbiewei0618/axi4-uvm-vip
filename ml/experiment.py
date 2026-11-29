"""Compare coverage-closure strategies by replaying cached simulations.

Every campaign has the same budget of simulations. A strategy picks an arm,
gets the coverage of one cached run of that arm (a seed it has not used yet),
and repeats. Each strategy runs many campaigns with different random streams.

  python3 ml/experiment.py --budget 60 --reps 30
"""
from __future__ import annotations

import argparse
import gzip
import json
from collections import defaultdict
from pathlib import Path

import numpy as np

from knobs import DEFAULT_ARM, KNOBS, arm_id, features, grid_arms
from strategies import UCB, DefaultRandom, LearnedTS, RandomKnobs

HERE = Path(__file__).resolve().parent


def read_cache(path: Path):
    """Cache format (gzip, one JSON object per line): first line {"bins": [...]},
    then one line per run {"arm", "seed", "passed", "hit": hex bitmask over bins}."""
    with gzip.open(path, "rt") as fh:
        bins = json.loads(fh.readline())["bins"]
        runs = [json.loads(line) for line in fh]
    return bins, runs


def load_cache(path: Path):
    all_bins, runs = read_cache(path)
    masks = [int(r["hit"], 16) for r in runs]
    failed = [r for r in runs if not r["passed"]]
    reachable = [i for i in range(len(all_bins)) if any(m >> i & 1 for m in masks)]
    universe = [all_bins[i] for i in reachable]                     # bins hit at least once
    by_arm: dict[str, list[np.ndarray]] = defaultdict(list)
    for r, m in zip(runs, masks):
        by_arm[r["arm"]].append(np.array([bool(m >> i & 1) for i in reachable]))
    return universe, all_bins, by_arm, failed


def build_arms():
    levels = grid_arms()
    names = [DEFAULT_ARM] + [arm_id(lv) for lv in levels]
    # the default arm sits outside the grid; give it its nearest grid encoding
    default_like = {"burst": "incr", "length": "mixed", "size": "word", "region": "ram",
                    "ready": "light", "ids": "many", "window": "off", "edge4k": "rare"}
    feats = np.array([features(default_like)] + [features(lv) for lv in levels])
    feature_names = [f"{k}={opt}" for k, opts in KNOBS.items() for opt in opts]
    return names, feats, feature_names


def campaign(strategy, arm_names, by_arm, budget, rng):
    n_bins = len(next(iter(by_arm.values()))[0])
    covered = np.zeros(n_bins, dtype=bool)
    order = {a: list(rng.permutation(len(by_arm[a]))) for a in arm_names}
    curve, picks = [], []
    for _ in range(budget):
        arm = strategy.choose(covered)
        name = arm_names[arm]
        pool = order[name]
        run = by_arm[name][pool.pop()] if pool else by_arm[name][rng.integers(len(by_arm[name]))]
        new = int(np.sum(run & ~covered))
        covered |= run
        strategy.update(arm, run, new)
        curve.append(covered.mean())
        picks.append(name)
    return np.array(curve), picks


def first_reach(curve: np.ndarray, target: float) -> int | None:
    idx = np.flatnonzero(curve >= target - 1e-12)
    return int(idx[0]) + 1 if len(idx) else None


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=str(HERE / "data" / "cache.jsonl.gz"))
    ap.add_argument("--budget", type=int, default=60)
    ap.add_argument("--reps", type=int, default=30)
    ap.add_argument("--out", default=str(HERE / "results"))
    ap.add_argument("--prior-var", type=float, default=1.0, help="chosen by tune.py")
    ap.add_argument("--warmup", type=int, default=2, help="chosen by tune.py")
    args = ap.parse_args()

    universe, all_bins, by_arm, failed = load_cache(Path(args.cache))
    arm_names, feats, feature_names = build_arms()
    default_index = 0
    n_bins = len(universe)
    print(f"{sum(len(v) for v in by_arm.values())} cached runs, {len(failed)} failed, "
          f"{len(all_bins)} bins in the model, {n_bins} reachable")

    makers = {
        "default random": lambda rng: DefaultRandom(feats, default_index, rng),
        "random knobs":   lambda rng: RandomKnobs(feats, default_index, rng),
        "UCB bandit":     lambda rng: UCB(feats, default_index, rng, n_bins=n_bins),
        "learned model (ours)": lambda rng: LearnedTS(feats, default_index, rng, n_bins=n_bins,
                                                      prior_var=args.prior_var, warmup=args.warmup),
    }
    results: dict[str, dict] = {}
    for name, make in makers.items():
        curves, all_picks = [], []
        for rep in range(args.reps):
            rng = np.random.default_rng(10_000 + rep)
            curve, picks = campaign(make(rng), arm_names, by_arm, args.budget, rng)
            curves.append(curve)
            all_picks.append(picks)
        curves = np.array(curves)
        results[name] = {"curves": curves.tolist(), "picks": all_picks}
        reach = {t: [first_reach(c, t) for c in curves] for t in (0.95, 0.99, 1.0)}
        print(f"{name:22s} mean cov @10={curves[:, 9].mean():.3f} @30={curves[:, 29].mean():.3f} "
              f"@{args.budget}={curves[:, -1].mean():.3f} | reach 100%: "
              f"{sum(r is not None for r in reach[1.0])}/{args.reps}")

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    meta = {"budget": args.budget, "reps": args.reps, "prior_var": args.prior_var, "warmup": args.warmup, "n_bins_model": len(all_bins),
            "n_bins_reachable": n_bins, "unreachable": sorted(set(all_bins) - set(universe)),
            "runs": sum(len(v) for v in by_arm.values()), "failed_runs": len(failed),
            "arms": len(arm_names)}
    (out / "replay.json").write_text(json.dumps({"meta": meta, "results": results}))

    # what the learned model believes about the hardest bins (fit on all cached runs)
    default_rate = np.mean(by_arm[DEFAULT_ARM], axis=0)
    hardest = np.argsort(default_rate)[:8]
    model = LearnedTS(feats, default_index, np.random.default_rng(0), n_bins=n_bins)
    rng = np.random.default_rng(1)
    for i, name in enumerate(arm_names):
        for run in by_arm[name][:2]:
            model.update(i, run, 0)
    lines = ["| bin | hit rate, default test | knob levels the model weights most |", "|---|---:|---|"]
    for b in hardest:
        top = model.explain(int(b), feature_names)
        lines.append(f"| `{universe[b]}` | {default_rate[b]:.1%} | "
                     + ", ".join(f"{f} ({w:+.1f})" for f, w in top) + " |")
    (out / "hard_bins.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
