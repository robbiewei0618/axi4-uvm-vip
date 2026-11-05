#!/usr/bin/env python3
"""Summarise an lcov .info file written by verilator_coverage (RTL files only)."""
import sys
from collections import defaultdict

def main(path):
    files, cur = defaultdict(lambda: {"lf": 0, "lh": 0, "brf": 0, "brh": 0}), None
    for line in open(path):
        line = line.strip()
        if line.startswith("SF:"):
            cur = line[3:]
        elif line.startswith("DA:") and cur:
            _, hits = line[3:].split(",")[:2]
            files[cur]["lf"] += 1
            files[cur]["lh"] += int(hits) > 0
        elif line.startswith("BRDA:") and cur:
            hits = line.split(",")[-1]
            files[cur]["brf"] += 1
            files[cur]["brh"] += hits not in ("-", "0")
    rtl = {f: v for f, v in files.items() if "/rtl/" in f}
    print("| RTL file | Lines hit | Line % | Branch/toggle points hit | Point % |")
    print("|---|---:|---:|---:|---:|")
    tl = th = tb = tbh = 0
    for f, v in sorted(rtl.items()):
        name = f.split("/rtl/")[-1]
        lp = 100.0 * v["lh"] / v["lf"] if v["lf"] else 100.0
        bp = 100.0 * v["brh"] / v["brf"] if v["brf"] else 100.0
        print(f"| {name} | {v['lh']}/{v['lf']} | {lp:.1f}% | {v['brh']}/{v['brf']} | {bp:.1f}% |")
        tl += v["lf"]; th += v["lh"]; tb += v["brf"]; tbh += v["brh"]
    if tl:
        print(f"| **total** | {th}/{tl} | **{100.0*th/tl:.1f}%** | {tbh}/{tb} | **{100.0*tbh/max(tb,1):.1f}%** |")

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "coverage.info")
