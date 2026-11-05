#!/usr/bin/env python3
"""
update_readme.py - regenerate the results block in README.md from the
machine-written outputs of run_regression.py (--cov) and bug_hunt.py, so the
README always reflects real logs.

  python3 scripts/run_regression.py --seeds 2 --cov
  python3 scripts/bug_hunt.py
  python3 scripts/update_readme.py
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REG = ROOT / "sim" / "regression" / "golden"
BUG = ROOT / "sim" / "regression" / "bug_hunt.json"


def main() -> int:
    reg = json.loads((REG / "results.json").read_text())
    runs = reg["results"]
    full = [r for r in runs if r["test"] == "axi4_full_test"]
    code = re.search(r"\| \*\*total\*\* \| (\d+)/(\d+) \| \*\*([\d.]+)%\*\* \| (\d+)/(\d+) \| \*\*([\d.]+)%\*\*",
                     (REG / "summary.md").read_text())
    tests = sorted({r["test"] for r in runs})
    seeds = sorted({r["seed"] for r in runs})

    def cov(key):
        vals = [f"{r['coverage'].get(key, 0):.1f} %" for r in full]
        return " / ".join(vals) + f" (seeds {', '.join(str(r['seed']) for r in full)})"

    lines = [
        "<!-- RESULTS:START -->",
        "### Results (generated from the regression / mutation logs by `scripts/update_readme.py`)",
        "",
        "| Metric | Value |",
        "|---|---|",
        f"| Regression | **{reg['passed']} / {reg['runs']} runs pass** ({len(tests)} tests × {len(seeds)} seeds) |",
        f"| Bursts checked | **{reg['bursts_checked']:,}** |",
        f"| Read bytes checked against the memory model | **{reg['bytes_checked']:,}** "
        f"({reg['race_bytes']:,} inside read/write race windows) |",
        f"| Responses returned out of order | **{reg['rd_reordered']:,} reads, {reg['wr_reordered']:,} writes** |",
        f"| Reads with interleaved R beats | **{reg['rd_interleaved']:,}** |",
    ]
    if full:
        lines += [
            f"| Burst coverage (`axi4_full_test`) | **{cov('AXI4 burst')}** |",
            f"| Read-interleave coverage | **{cov('AXI4 read-interleave')}** |",
            f"| Read/write race coverage | **{cov('Read/write race')}** |",
        ]
    if code:
        lines += [
            f"| RTL line coverage (merged) | **{code.group(3)} %** ({code.group(1)}/{code.group(2)}) |",
            f"| RTL toggle/branch points (merged) | **{code.group(6)} %** ({code.group(4)}/{code.group(5)}) |",
        ]
    if BUG.exists():
        camp = json.loads(BUG.read_text())
        muts = {k: v for k, v in camp.items() if k != "golden"}
        caught = sum(any(not r["passed"] for r in v) for v in muts.values())
        dut = [k for k in muts if k.startswith("BUG_")]
        vip = [k for k in muts if k.startswith("TB_BUG_")]
        lines.append(f"| Injected bugs detected (mutation testing) | **{caught} / {len(muts)}** "
                     f"({len(dut)} in the slave, {len(vip)} in the VIP) |")
    lines += [
        "",
        "Details: [regression summary](docs/results.md) · "
        "[mutation campaign](docs/bug_injection.md) · [bring-up bug log](docs/bug_log.md)",
        "<!-- RESULTS:END -->",
    ]

    readme = ROOT / "README.md"
    text = readme.read_text()
    new = re.sub(r"<!-- RESULTS:START -->.*?<!-- RESULTS:END -->", "\n".join(lines), text, flags=re.S)
    readme.write_text(new)

    # keep a copy of the full regression table in docs/
    (ROOT / "docs" / "results.md").write_text(
        (REG / "summary.md").read_text().replace("# Regression `golden`", "# Regression results"))
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
