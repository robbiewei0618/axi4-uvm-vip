#!/usr/bin/env python3
"""
cov_summary.py - RTL code coverage from Verilator coverage .dat files.

Reports line, branch and toggle coverage SEPARATELY, first raw, then after
excluding points that can never be hit. Every exclusion rule says which
points it covers, why they are unreachable and what enforces that; any unhit
point no rule explains is listed as an open hole, never hidden.

  python3 scripts/cov_summary.py sim/regression/golden/*.dat
  python3 scripts/cov_summary.py --json out.json sim/regression/golden/*.dat

Only points in rtl/ files are counted (sim/coverage.vlt already turns
coverage off for the UVM library and the testbench).
"""
import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

# (metric, regex on the point's description, rule name, reason)
EXCLUSIONS = [
    ("toggle", r"^(awsize|arsize)\[2\]:|^(awq_size|rs_size)\[\d+\]\[2\]:", "AxSIZE bit 2",
     "AxSIZE >= 4 means a beat wider than the 32-bit bus: illegal (A3.4.1), never "
     "generated (axi4_txn c_legal: size <= 2) and asserted by SVA M5-M9 (M8). The port and "
     "the per-slot copies are 3 bits wide because AxSIZE is 3 bits in the spec."),
    ("toggle", r"^(awq_wmask|rs_wmask)\[\d+\]\[1[0-5]\]:", "WRAP mask bits 10-15",
     "wrap_mask() = ((len+1) << size) - 1 <= 256*4 - 1 = 1023 for every legal burst, so only "
     "bits 0-9 can ever be 1. The register is ADDR_W (16) bits so it can be ANDed with addresses; "
     "narrowing it only to please toggle coverage would change the design for no functional reason."),
]

METRICS = ("line", "branch", "toggle")


def parse_dat(paths):
    """Sum hit counts per coverage point over all files (RTL points only)."""
    points = defaultdict(int)
    info = {}
    for p in paths:
        text = Path(p).read_text(encoding="latin1")
        for key, count in re.findall(r"^C '(.*)' (\d+)$", text, re.M):
            d = dict(kv.split("\x02", 1) for kv in key.split("\x01") if "\x02" in kv)
            f = d.get("f", "")
            if "/rtl/" not in f:
                continue
            k = (d.get("t", "?"), f, d.get("l"), d.get("n"), d.get("o"), d.get("h"))
            points[k] += int(count)
            info[k] = d
    return points, info


def summarize(points):
    rows = {}
    unhit = []
    excluded = defaultdict(list)
    for m in METRICS:
        keys = [k for k in points if k[0] == m]
        hit = sum(1 for k in keys if points[k] > 0)
        rows[m] = {"points": len(keys), "hit": hit, "excluded": 0}
    for k, n in points.items():
        if n > 0 or k[0] not in METRICS:
            continue
        rule = next((r for r in EXCLUSIONS if r[0] == k[0] and re.search(r[1], k[4] or "")), None)
        if rule:
            excluded[rule[2]].append(k)
            rows[k[0]]["excluded"] += 1
        else:
            unhit.append(k)
    for m, r in rows.items():
        r["raw_pct"] = 100.0 * r["hit"] / r["points"] if r["points"] else 100.0
        reach = r["points"] - r["excluded"]
        r["adj_pct"] = 100.0 * r["hit"] / reach if reach else 100.0
    return rows, excluded, unhit


def where(keys):
    """'rtl/x.sv:12,34' for a group of points."""
    by_file = defaultdict(set)
    for k in keys:
        by_file[Path(k[1]).name].add(int(k[2]))
    return "; ".join(f"rtl/{f}:" + ",".join(str(l) for l in sorted(ls)) for f, ls in sorted(by_file.items()))


def signals(keys):
    names = sorted({re.sub(r"\[\d+\]", "[i]", (k[4] or "").split(":")[0]) for k in keys})
    return ", ".join(names)


def to_markdown(rows, excluded, unhit):
    out = ["| Metric | Points | Hit | Raw | Unreachable (excluded) | Reachable hit |",
           "|---|---:|---:|---:|---:|---:|"]
    for m in METRICS:
        r = rows[m]
        out.append(f"| {m} | {r['points']} | {r['hit']} | **{r['raw_pct']:.1f}%** | {r['excluded']} | "
                   f"**{r['adj_pct']:.1f}%** ({r['hit']}/{r['points'] - r['excluded']}) |")
    if excluded:
        out += ["", "Excluded as unreachable (each point is still counted in *Raw*):", "",
                "| Rule | Points | Signals | Where | Why it can never be hit |", "|---|---:|---|---|---|"]
        for rule in EXCLUSIONS:
            keys = excluded.get(rule[2], [])
            if keys:
                out.append(f"| {rule[2]} | {len(keys)} | `{signals(keys)}` | {where(keys)} | {rule[3]} |")
    out += ["", f"Open holes (unhit, not explained by a rule): **{len(unhit)}**"]
    for k in sorted(unhit, key=lambda k: (k[0], int(k[2] or 0), k[4] or "")):
        out.append(f"- {k[0]} `{k[4]}` at rtl/{Path(k[1]).name}:{k[2]}")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dat", nargs="+", help="Verilator coverage .dat files (merged)")
    ap.add_argument("--json", default=None, help="also write the numbers as JSON")
    args = ap.parse_args()
    points, _ = parse_dat(args.dat)
    if not points:
        sys.exit("no RTL coverage points found")
    rows, excluded, unhit = summarize(points)
    print(to_markdown(rows, excluded, unhit))
    if args.json:
        Path(args.json).write_text(json.dumps({
            "metrics": rows,
            "excluded": {k: len(v) for k, v in excluded.items()},
            "open_holes": [f"{k[0]} {k[4]} @ {Path(k[1]).name}:{k[2]}" for k in unhit],
        }, indent=2))


if __name__ == "__main__":
    main()
