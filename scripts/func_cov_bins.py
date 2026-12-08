#!/usr/bin/env python3
"""
func_cov_bins.py - hit count of every functional-coverage bin, merged over
Verilator coverage .dat files (written with --coverage-user).

  python3 scripts/func_cov_bins.py sim/regression/golden/*.dat
  python3 scripts/func_cov_bins.py --match outstanding sim/regression/golden/cov_axi4_full_test_*.dat

Ignore / illegal bins are listed with their hit count too: an ignore_bins that
is ever hit means the reasoning behind it was wrong (this is how the old
"reads never exceed 4 outstanding" exclusion was found to hide a real bin).
"""
import argparse
import re
from collections import defaultdict
from pathlib import Path


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dat", nargs="+")
    ap.add_argument("--match", default="", help="only bins whose name contains this text")
    args = ap.parse_args()

    hits, kind = defaultdict(int), {}
    for p in args.dat:
        for key, count in re.findall(r"^C '(.*)' (\d+)$", Path(p).read_text(encoding="latin1"), re.M):
            d = dict(kv.split("\x02", 1) for kv in key.split("\x01") if "\x02" in kv)
            if d.get("t") != "covergroup":
                continue
            name = d["h"].split("::")[-1] if "::" in d["h"] else d["h"]
            name = f"{d['h'].split('::')[-2]}::{name}" if d["h"].count("::") >= 2 else name
            hits[name] += int(count)
            kind[name] = d.get("Bt", "")

    names = sorted(n for n in hits if args.match in n)
    print("| Bin | Kind | Hits |\n|---|---|---:|")
    for n in names:
        print(f"| `{n}` | {kind[n] or 'bin'} | {hits[n]:,} |")
    holes = [n for n in names if not kind[n] and hits[n] == 0]
    bad = [n for n in names if kind[n] in ("ignore", "illegal") and hits[n] != 0]
    print(f"\nregular bins never hit: {len(holes)}" + ("".join(f"\n- {n}" for n in holes)))
    print(f"ignore / illegal bins that were hit: {len(bad)}" + ("".join(f"\n- {n}" for n in bad)))


if __name__ == "__main__":
    main()
