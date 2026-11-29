"""Run every arm of the knob grid with several seeds and store which bins each run hit.

The cache lets the strategies be compared on identical simulation results
(trace-driven replay) instead of re-simulating every campaign.

  python3 ml/collect.py --seeds 6 --default-seeds 150 --txns 25 --workers 14
"""
from __future__ import annotations

import argparse
import gzip
import json
import time
from pathlib import Path

from knobs import DEFAULT_ARM, DEFAULT_PLUSARGS, arm_id, grid_arms, plusargs
from sim import run_many

DATA = Path(__file__).resolve().parent / "data"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=6, help="seeds per grid arm")
    ap.add_argument("--default-seeds", type=int, default=150, help="seeds for the default arm")
    ap.add_argument("--txns", type=int, default=25, help="+NUM_TXNS per simulation")
    ap.add_argument("--workers", type=int, default=14)
    ap.add_argument("--out", default=str(DATA / "cache.jsonl.gz"))
    args = ap.parse_args()

    jobs: list[tuple[str, list[str], int]] = []
    for s in range(1, args.default_seeds + 1):
        jobs.append((DEFAULT_ARM, DEFAULT_PLUSARGS, 1000 + s))
    for levels in grid_arms():
        for s in range(1, args.seeds + 1):
            jobs.append((arm_id(levels), plusargs(levels), s))

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    start, batch, bins = time.time(), 200, None
    with gzip.open(out, "wt") as fh:
        for i in range(0, len(jobs), batch):
            chunk = jobs[i:i + batch]
            results = run_many([(pa, seed) for _, pa, seed in chunk], args.txns, args.workers)
            for (arm, _, seed), res in zip(chunk, results):
                if bins is None:                       # every run reports the same bin list
                    bins = sorted(res["bins"])
                    index = {b: k for k, b in enumerate(bins)}
                    fh.write(json.dumps({"bins": bins}) + "\n")
                mask = 0
                for name, count in res["bins"].items():
                    if count > 0:
                        mask |= 1 << index[name]
                fh.write(json.dumps({"arm": arm, "seed": seed, "passed": res["passed"],
                                     "hit": format(mask, "x")}) + "\n")
            fh.flush()
            print(f"{i + len(chunk)}/{len(jobs)} runs, {time.time() - start:.0f}s", flush=True)


if __name__ == "__main__":
    main()
