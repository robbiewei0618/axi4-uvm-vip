#!/usr/bin/env python3
"""
bug_hunt.py - mutation / bug-injection campaign.

A testbench that never fails proves nothing. For every BUG_* define this
script builds a mutant, runs a short detection suite and records which tests
and which checkers caught it. The bug-free design must pass the same suite.

Two passes per mutant, on the same build:
  1. all checkers on (SVA + monitor + scoreboard, black-box and white-box):
     the official result
  2. SVA switched off (+NO_SVA), three scoreboard set-ups - to show what the
     scoreboard catches by itself, and old vs new:
       legacy     +SB_LEGACY +NO_WHITEBOX  original per-byte check, window to the R handshake
       black-box  +NO_WHITEBOX             whole-beat check, window to the first RVALID
       black+white                         ... plus the exact white-box check
     A pass-2 run is only valid if its log has no [AXI4-SVA] message at all.

The newer mutants also print BUG-ACTIVATION (triggered / effective) from the
RTL, so "never detected" can be told apart from "never exposed".

  python3 scripts/bug_hunt.py                       # every bug
  python3 scripts/bug_hunt.py --bugs BUG_TORN_READ  # some bugs
Writes docs/bug_injection.md and sim/regression/bug_hunt.json.
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import shutil
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_regression as rr  # noqa: E402

ROOT = rr.ROOT

# name -> (where, effect)
BUGS = {
    "BUG_WRAP_MASK":     ("slave", "WRAP window computed half size"),
    "BUG_FIXED_AS_INCR": ("slave", "FIXED bursts increment the address"),
    "BUG_NARROW_INCR":   ("slave", "narrow INCR steps by bus width, not transfer size"),
    "BUG_W_ORDER":       ("slave", "W data applied to the newest AW, not the oldest"),
    "BUG_B_EARLY":       ("slave", "BRESP sent after the first W beat, not the last"),
    "BUG_BID":           ("slave", "BID taken from the oldest slot when reordering"),
    "BUG_SAME_ID_ORDER": ("slave", "reads of the same ID returned out of order"),
    "BUG_RLAST_EARLY":   ("slave", "RLAST asserted one beat early"),
    "BUG_DECERR":        ("slave", "unmapped addresses answer OKAY"),
    "BUG_RDATA_REFRESH": ("slave", "RDATA reloads from RAM while the beat waits for RREADY"),
    "BUG_TORN_READ":     ("slave", "upper half-word of a write lands one clock late (torn word)"),
    "BUG_STALE_READ":    ("slave", "read buffer reused for the same word, never invalidated by writes"),
    "BUG_W_DROP":        ("slave", "RAM write lost when W and B hand shake on the same clock"),
    "BUG_R_DUP":         ("slave", "RVALID sometimes not cleared: the same R beat goes out twice"),
    "TB_BUG_4K":         ("VIP",   "master constraint allows INCR across 4 KB"),
    "TB_BUG_STRB":       ("VIP",   "master drives WSTRB outside the valid byte lanes"),
}

# short detection suite: (test, +NUM_TXNS)
SUITE = [
    ("axi4_directed_test", None),
    ("axi4_random_test", 400),
    ("axi4_long_test", 40),
    ("axi4_ooo_test", 10),
    ("axi4_race_test", 200),
    ("axi4_backpressure_test", 200),
    ("axi4_read_wait_test", 100),
]
SHORT = {"axi4_directed_test": "directed", "axi4_random_test": "random", "axi4_long_test": "long",
         "axi4_ooo_test": "ooo", "axi4_race_test": "race", "axi4_backpressure_test": "backpr.",
         "axi4_read_wait_test": "read wait"}

ABLATION = [
    ("legacy",      ["+NO_SVA", "+NO_WHITEBOX", "+SB_LEGACY"]),
    ("black-box",   ["+NO_SVA", "+NO_WHITEBOX"]),
    ("black+white", ["+NO_SVA"]),
]
SB_IDS = {"MEM_SB", "MEM_SB_BEAT", "MEM_SB_WB", "MEM_SB_LEGACY"}
RE_ACT = re.compile(r"BUG-ACTIVATION (\w+) triggered=(\d+) effective=(\d+)")


def run_all(simv, outdir, jobs, seed, plusargs, label):
    with cf.ThreadPoolExecutor(max_workers=jobs) as ex:
        futs = [ex.submit(rr.run_one, simv, outdir, t, seed, n, 900, plusargs, label) for t, n in SUITE]
        res = [f.result() for f in futs]
    for r in res:
        text = (ROOT / r["log"]).read_text(errors="replace")
        r["sva_messages"] = text.count("[AXI4-SVA]")
        acts = RE_ACT.findall(text)
        r["activation"] = [int(acts[0][1]), int(acts[0][2])] if acts else None
    return res


def campaign_one(bug, jobs, seed):
    rr.build(bug, jobs)
    simv = rr.build_dir(bug) / "Vtb_top"
    outdir = rr.SIM / "regression" / "bug_hunt" / (bug or "golden")
    if outdir.exists():
        shutil.rmtree(outdir)
    outdir.mkdir(parents=True)
    out = {"all": run_all(simv, outdir, jobs, seed, [], "")}
    for name, plus in ABLATION:
        out[name] = run_all(simv, outdir, jobs, seed, plus, "_" + name.replace("+", "_"))
    return out


def activation(result):
    """BUG-ACTIVATION summed over the suite. All four set-ups run the same build,
    seed and stimulus, but a run with SVA on stops at the first assertion failure
    (Verilator's default) before the RTL prints its counters, so per test the
    longest run's counters are used."""
    total, seen = [0, 0], False
    for test, _ in SUITE:
        acts = [r["activation"] for runs in result.values() for r in runs
                if r["test"] == test and r["activation"]]
        if acts:
            seen = True
            best = max(acts, key=lambda a: a[0])
            total[0] += best[0]
            total[1] += best[1]
    return f"{total[0]} / {total[1]}" if seen else "-"


def detected(runs):
    return [r["test"] for r in runs if not r["passed"]]


def sb_detected(runs):
    """tests where a scoreboard error id fired"""
    return [r["test"] for r in runs if not r["passed"] and set(r["checkers"]) & SB_IDS]


def cell(text):
    text = re.sub(r"\s+", " ", text or "").replace("|", "\\|")
    return text if len(text) <= 120 else text[:120] + "…"


def report(campaign, bugs, seed, wall):
    golden = campaign.get("golden")
    wall = campaign.get("_meta", {}).get("wall_s", wall)
    lines = ["# Bug-injection (mutation) campaign", "",
             "Generated by `scripts/bug_hunt.py`. Each row is a separate build with one `BUG_*` define.",
             f"Seed {seed}; detection suite: " + ", ".join(f"{SHORT[t]}" + (f" ({n})" if n else "")
                                                         for t, n in SUITE) + ".", ""]
    if golden:
        ok = all(r["passed"] for runs in golden.values() for r in runs)
        lines += [f"Bug-free design: **{'passes' if ok else 'FAILS'}** every test of the suite in all four "
                  "checker set-ups below (no false alarms).", ""]
    # ---- pass 1
    lines += ["## 1. All checkers on (official result)", "",
              "✗ = the test **failed** (bug detected), · = passed. *Activation* = how often the RTL bug fired / "
              "how often that changed what the master sees, summed over the suite (newer mutants only; "
              "counted by the mutant itself, see `rtl/axi4_mem_slave.sv`).", "",
              "With SVA on, Verilator stops a run at the first assertion failure, so *Caught by* lists the "
              "checkers that fired up to that point; section 2 shows the scoreboard on its own.", "",
              "| Bug | Where | Effect | " + " | ".join(SHORT[t] for t, _ in SUITE) +
              " | Caught by | Activation | First error (log) |",
              "|---|---|---|" + "---|" * len(SUITE) + "---|---|---|"]
    n_det = 0
    for bug in bugs:
        runs = {r["test"]: r for r in campaign[bug]["all"]}
        marks = ["✗" if not runs[t]["passed"] else "·" for t, _ in SUITE]
        n_det += "✗" in marks
        checkers = sorted({c for r in runs.values() if not r["passed"] for c in r["checkers"]})
        first = next((runs[t] for t, _ in SUITE if not runs[t]["passed"]), None)
        act = activation(campaign[bug])
        where, effect = BUGS[bug]
        err = f"`{cell(first['first_error'])}` ({first['log']})" if first else "-"
        lines.append(f"| `{bug}` | {where} | {effect} | " + " | ".join(marks) +
                     f" | {', '.join(checkers) or '-'} | {act} | {err} |")
    lines += ["", f"**{n_det}/{len(bugs)} injected bugs detected with every checker on.**", ""]
    # ---- pass 2
    lines += ["## 2. SVA switched off: what the scoreboard catches by itself", "",
              "Same build, `+NO_SVA` (all assertions off at time 0). Each cell = tests failed out of "
              f"{len(SUITE)}; in brackets the tests where a **scoreboard** error fired "
              "(`MEM_SB*`). *Other* = non-scoreboard checkers that still fired (monitor, driver, watchdog).", "",
              "| Bug | legacy SB | new black-box SB | black-box + white-box | Other checkers | SVA messages |",
              "|---|---|---|---|---|---:|"]
    for bug in bugs:
        row = [f"`{bug}`"]
        others, sva = set(), 0
        for name, _ in ABLATION:
            runs = campaign[bug][name]
            row.append(f"{len(detected(runs))} ({len(sb_detected(runs))})")
            others |= {c for r in runs if not r["passed"] for c in r["checkers"]} - SB_IDS
            sva += sum(r["sva_messages"] for r in runs)
        row += [", ".join(sorted(others)) or "-", str(sva)]
        lines.append("| " + " | ".join(row) + " |")
    lines += ["", f"Campaign wall time {wall:.0f}s (2 CPU cores).", "",
              "`TB_BUG_*` rows are mutants of the **VIP**, not the DUT: only the bound SVA checker",
              "polices the testbench's own stimulus, so with SVA off they are expected to pass.", ""]
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bugs", nargs="*", default=list(BUGS))
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--seed", type=int, default=11)
    ap.add_argument("--skip-golden", action="store_true")
    ap.add_argument("--no-report", action="store_true", help="do not rewrite docs/bug_injection.md")
    args = ap.parse_args()

    out_json = rr.SIM / "regression" / "bug_hunt.json"
    campaign = json.loads(out_json.read_text()) if out_json.exists() else {}
    t0 = time.time()
    if not args.skip_golden:
        campaign["golden"] = campaign_one(None, args.jobs, args.seed)
        bad = [f"{cfg}:{r['test']}" for cfg, runs in campaign["golden"].items() for r in runs if not r["passed"]]
        print(f"[golden] {'PASS' if not bad else 'FAIL: ' + ', '.join(bad)}", flush=True)
        out_json.write_text(json.dumps(campaign, indent=2))
        if bad:
            sys.exit("golden design must pass the detection suite in every set-up")

    for bug in args.bugs:
        campaign[bug] = campaign_one(bug, args.jobs, args.seed)
        c = campaign[bug]
        print(f"[{bug}] all checkers: {len(detected(c['all']))}/{len(SUITE)} tests | SVA off: " +
              ", ".join(f"{n} {len(detected(c[n]))} (SB {len(sb_detected(c[n]))})" for n, _ in ABLATION),
              flush=True)
        out_json.write_text(json.dumps(campaign, indent=2))
        shutil.rmtree(rr.build_dir(bug), ignore_errors=True)        # bound disk use

    bugs = [b for b in BUGS if b in campaign]
    if args.bugs or not args.skip_golden:              # this invocation ran something: record its time
        campaign["_meta"] = {"wall_s": round(time.time() - t0)}
        out_json.write_text(json.dumps(campaign, indent=2))
    md = report(campaign, bugs, args.seed, time.time() - t0)
    if not args.no_report:
        (ROOT / "docs" / "bug_injection.md").write_text(md)
    print(md)
    return 0 if all(detected(campaign[b]["all"]) for b in bugs) else 1


if __name__ == "__main__":
    sys.exit(main())
