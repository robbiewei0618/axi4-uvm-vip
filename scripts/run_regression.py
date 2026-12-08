#!/usr/bin/env python3
"""
run_regression.py - multi-test, multi-seed regression for the AXI4 UVM VIP
environment (Verilator).

  python3 scripts/run_regression.py                       # all tests x 2 seeds
  python3 scripts/run_regression.py --seeds 5 --jobs 4
  python3 scripts/run_regression.py --tests axi4_random_test --num-txns 5000
  python3 scripts/run_regression.py --bug BUG_WRAP_MASK   # run against a mutant
  python3 scripts/run_regression.py --cov                 # + RTL line/branch/toggle coverage

A run passes only if the log contains "*** TEST PASSED ***" and zero
UVM_ERROR / UVM_FATAL. Results go to sim/regression/<tag>/ as per-run logs,
results.json and summary.md.
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SIM = ROOT / "sim"

# test name -> default +NUM_TXNS (None = test's own default)
TESTS = {
    "axi4_smoke_test":        None,
    "axi4_directed_test":     None,
    "axi4_random_test":       None,
    "axi4_long_test":         None,
    "axi4_ooo_test":          None,
    "axi4_race_test":         None,
    "axi4_backpressure_test": None,
    "axi4_read_wait_test":    None,
    "axi4_reset_test":        None,
    "axi4_full_test":         None,   # everything in one run, in phases: coverage closure
}

RE_SEV   = re.compile(r"^(UVM_ERROR|UVM_FATAL)\s*:\s*(\d+)", re.M)
RE_COV   = re.compile(r"\[COV\] (.+?) coverage: ([\d.]+)%")
RE_MEMSB = re.compile(r"\[MEM_SB\] checked (\d+) writes, (\d+) reads \((\d+) beats, (\d+) bytes, (\d+) in read/write race windows\)")
RE_SB2   = re.compile(r"read check=(\S+) race_beats=(\d+) waited_beats=(\d+) late_write_beats=(\d+) "
                      r"whitebox_beats=(\d+) same_clock_rw=(\d+) longest_read=(\d+)ns history=\d+ns "
                      r"resets=(\d+) bytes_from_before_reset=(\d+)")
RE_MON   = re.compile(r"observed \d+ writes \((\d+) reordered\), \d+ reads \((\d+) reordered, (\d+) interleaved\)")
RE_SVA   = re.compile(r"\[(AXI4)-SVA\] ([\w-]+):")
RE_FIRST = re.compile(r"^(?:UVM_ERROR|UVM_FATAL) \S+ @ \d+: \S+ (\[\w+\].*)$"
                      r"|^(?:\[\d+\] )?%Error: .*?(\[AXI4-SVA\].*)$", re.M)
RE_SIMT  = re.compile(r"\$finish at ([\d.]+)(\w+);")


def build_dir(bug: str | None, cov: bool = False, no_sva: bool = False) -> Path:
    return SIM / ("build" + (f"_{bug}" if bug else "") + ("_nosva" if no_sva else "") + ("_cov" if cov else ""))


def build(bug: str | None, jobs: int, cov: bool = False, no_sva: bool = False) -> None:
    cmd = ["make", "-C", str(SIM), "build", f"JOBS={jobs}"]
    if bug:
        cmd.append(f"BUG={bug}")
    if no_sva:
        cmd.append("NO_SVA=1")
    if cov:
        cmd.append("COV=1")
    print(f"[build] {' '.join(cmd)}", flush=True)
    t0 = time.time()
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode != 0:
        print(r.stdout[-4000:])
        sys.exit(f"[build] FAILED ({bug or 'golden'})")
    print(f"[build] done in {time.time() - t0:.0f}s", flush=True)


def parse_log(text: str) -> dict:
    sev = {k: int(v) for k, v in RE_SEV.findall(text)}
    res = {
        "passed": ("*** TEST PASSED ***" in text) and sev.get("UVM_ERROR", 0) == 0
                  and sev.get("UVM_FATAL", 0) == 0,
        "errors": sev.get("UVM_ERROR", 0),
        "fatals": sev.get("UVM_FATAL", 0),
        "coverage": {name: float(p) for name, p in RE_COV.findall(text)},
        "writes": 0, "reads": 0, "beats": 0, "bytes": 0, "race_bytes": 0,
        "read_check": None, "race_beats": 0, "waited_beats": 0, "late_write_beats": 0,
        "whitebox_beats": 0, "same_clock_rw": 0, "longest_read_ns": 0, "resets": 0,
        "bytes_from_before_reset": 0,
        "wr_reordered": 0, "rd_reordered": 0, "rd_interleaved": 0,
        "sva": sorted({f"{a}-{b}" for a, b in RE_SVA.findall(text)}),
        "first_error": None,
        "sim_time": None,
    }
    if m := RE_MEMSB.search(text):
        (res["writes"], res["reads"], res["beats"], res["bytes"],
         res["race_bytes"]) = (int(g) for g in m.groups())
    if m := RE_SB2.search(text):
        res["read_check"] = m.group(1)
        (res["race_beats"], res["waited_beats"], res["late_write_beats"], res["whitebox_beats"],
         res["same_clock_rw"], res["longest_read_ns"], res["resets"],
         res["bytes_from_before_reset"]) = (int(g) for g in m.groups()[1:])
    if m := RE_MON.search(text):
        res["wr_reordered"], res["rd_reordered"], res["rd_interleaved"] = (int(g) for g in m.groups())
    if m := RE_FIRST.search(text):
        res["first_error"] = (m.group(1) or m.group(2)).strip()[:300]
    if m := RE_SIMT.search(text):
        res["sim_time"] = f"{m.group(1)}{m.group(2)}"
    # which checker classes fired
    ids = set(re.findall(r"^UVM_(?:ERROR|FATAL) \S+ @ \d+: \S+ \[(\w+)\]", text, re.M))
    res["checkers"] = sorted(ids | set(res["sva"]))
    return res


def run_one(simv: Path, outdir: Path, test: str, seed: int, num_ops: int | None,
            timeout: int, plusargs: list[str] | None = None, label: str = "") -> dict:
    log = outdir / f"{test}_s{seed}{label}.log"
    args = [str(simv), f"+UVM_TESTNAME={test}", f"+verilator+seed+{seed}",
            "+VERBOSITY=LOW", f"+verilator+coverage+file+{outdir}/cov_{test}_s{seed}{label}.dat"]
    if num_ops:
        args.append(f"+NUM_TXNS={num_ops}")
    args += plusargs or []
    t0 = time.time()
    try:
        r = subprocess.run(args, cwd=simv.parent, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True, timeout=timeout)
        text = r.stdout
    except subprocess.TimeoutExpired as e:
        text = (e.stdout or b"").decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        text += f"\nUVM_FATAL REGRESSION @ 0: timeout [TIMEOUT] wall-clock timeout {timeout}s\nUVM_FATAL :    1\n"
    log.write_text(text)
    res = parse_log(text)
    res.update(test=test, seed=seed, wall=round(time.time() - t0, 1), log=str(log.relative_to(ROOT)))
    return res


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tests", nargs="*", default=list(TESTS), help="tests to run")
    ap.add_argument("--seeds", type=int, default=2, help="number of seeds per test")
    ap.add_argument("--seed-base", type=int, default=1)
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--num-txns", type=int, default=None, help="override +NUM_TXNS for every test")
    ap.add_argument("--bug", default=None, help="inject a BUG_* define (mutation run)")
    ap.add_argument("--no-build", action="store_true")
    ap.add_argument("--timeout", type=int, default=900, help="per-run wall-clock timeout [s]")
    ap.add_argument("--tag", default=None, help="output sub-directory name")
    ap.add_argument("--cov", action="store_true",
                    help="build with RTL line/toggle coverage and write a code-coverage summary")
    args = ap.parse_args()

    for t in args.tests:
        if t not in TESTS:
            sys.exit(f"unknown test {t}")

    if not args.no_build:
        build(args.bug, args.jobs, args.cov)
    simv = build_dir(args.bug, args.cov) / "Vtb_top"
    if not simv.exists():
        sys.exit(f"{simv} not found (run without --no-build)")

    tag = args.tag or (args.bug or "golden")
    outdir = SIM / "regression" / tag
    outdir.mkdir(parents=True, exist_ok=True)

    jobs = [(t, args.seed_base + i) for t in args.tests for i in range(args.seeds)]
    print(f"[run] {len(jobs)} runs on {args.jobs} workers -> {outdir.relative_to(ROOT)}", flush=True)
    results = []
    t0 = time.time()
    with cf.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(run_one, simv, outdir, t, s,
                          args.num_txns if args.num_txns else TESTS.get(t), args.timeout): (t, s)
                for t, s in jobs}
        for f in cf.as_completed(futs):
            r = f.result()
            results.append(r)
            status = "PASS" if r["passed"] else "FAIL"
            print(f"  {status}  {r['test']:<24} seed={r['seed']:<4} bursts={r['writes'] + r['reads']:<6} "
                  f"wall={r['wall']:>6}s" + ("" if r["passed"] else f"  <- {r['first_error']}"), flush=True)
    results.sort(key=lambda r: (r["test"], r["seed"]))
    total_wall = time.time() - t0

    n_pass = sum(r["passed"] for r in results)
    total = lambda key: sum(r[key] for r in results)
    summary = {
        "tag": tag, "bug": args.bug, "runs": len(results), "passed": n_pass,
        "failed": len(results) - n_pass, "wall_s": round(total_wall, 1),
        "bursts_checked": sum(r["writes"] + r["reads"] for r in results),
        "bytes_checked": total("bytes"),
        "race_bytes": total("race_bytes"),
        "race_beats": total("race_beats"),
        "waited_beats": total("waited_beats"),
        "late_write_beats": total("late_write_beats"),
        "whitebox_beats": total("whitebox_beats"),
        "same_clock_rw": total("same_clock_rw"),
        "longest_read_ns": max((r["longest_read_ns"] for r in results), default=0),
        "rd_reordered": total("rd_reordered"),
        "rd_interleaved": total("rd_interleaved"),
        "wr_reordered": total("wr_reordered"),
        "results": results,
    }

    lines = [f"# Regression `{tag}`", "",
             f"**{n_pass}/{len(results)} passed** in {total_wall:.0f}s wall  |  "
             f"{summary['bursts_checked']:,} bursts checked  |  {summary['bytes_checked']:,} read bytes "
             f"checked ({summary['race_bytes']:,} inside read/write race windows)  |  "
             f"{summary['rd_reordered']:,} reads / {summary['wr_reordered']:,} writes returned out of order, "
             f"{summary['rd_interleaved']:,} reads interleaved", "",
             f"Read check: {summary['race_beats']:,} beats had more than one legal value, "
             f"{summary['waited_beats']:,} beats waited for RREADY and {summary['late_write_beats']:,} of them "
             f"had their word written while waiting; {summary['whitebox_beats']:,} RAM beats matched the exact "
             f"white-box value ({summary['same_clock_rw']:,} read and written on the same clock); "
             f"longest read {summary['longest_read_ns']:,} ns (history kept 200,000 ns).", "",
             "| Test | Seed | Result | Bursts | Read bytes | Race beats | Late-write beats | RD reord. | WR reord. | "
             "Interleaved | Burst cov | Strobe cov | Handshake cov | Race cov | Sim time | Wall |",
             "|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for r in results:
        c = r["coverage"]
        lines.append(f"| {r['test']} | {r['seed']} | {'PASS' if r['passed'] else '**FAIL**'} | "
                     f"{r['writes'] + r['reads']:,} | {r['bytes']:,} | {r['race_beats']:,} | "
                     f"{r['late_write_beats']:,} | {r['rd_reordered']:,} | {r['wr_reordered']:,} | "
                     f"{r['rd_interleaved']:,} | {c.get('AXI4 burst', 0):.1f}% | "
                     f"{c.get('AXI4 write-strobe', 0):.1f}% | {c.get('AXI4 handshake', 0):.1f}% | "
                     f"{c.get('Read/write race', 0):.1f}% | {r['sim_time'] or '-'} | {r['wall']}s |")
    fails = [r for r in results if not r["passed"]]
    if fails:
        lines += ["", "## Failures", ""]
        for r in fails:
            lines.append(f"- `{r['test']}` seed {r['seed']}: checkers {', '.join(r['checkers']) or '?'} "
                         f"- {r['first_error']}")
    if args.cov:
        dats = sorted(str(p) for p in outdir.glob("*.dat"))
        cov_json = outdir / "code_coverage.json"
        table = subprocess.run([sys.executable, str(ROOT / "scripts" / "cov_summary.py"),
                                "--json", str(cov_json), *dats],
                               stdout=subprocess.PIPE, text=True, check=True).stdout
        summary["code_coverage"] = json.loads(cov_json.read_text())
        lines += ["", "## RTL code coverage (merged over all runs)", "", table.rstrip()]
    (outdir / "results.json").write_text(json.dumps(summary, indent=2))
    (outdir / "summary.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())
