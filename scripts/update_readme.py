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
        f"| Regression | **{reg['passed']} / {reg['runs']} runs pass** ({len(tests)} tests × {len(seeds)} seeds, "
        "every checker on) |",
        f"| Bursts checked | **{reg['bursts_checked']:,}** |",
        f"| Read bytes checked against the memory model | **{reg['bytes_checked']:,}** "
        f"({reg['race_bytes']:,} inside read/write race windows) |",
        f"| Read beats with more than one legal value | **{reg['race_beats']:,}** |",
        f"| Read beats whose word was written while they waited for RREADY | **{reg['late_write_beats']:,}** "
        "(the old window would also have accepted the later value here; the new one does not) |",
        f"| RAM read beats matched to the exact white-box value | **{reg['whitebox_beats']:,}** "
        f"({reg['same_clock_rw']:,} read and written on the same clock) |",
        f"| Longest read (AR to last beat) | {reg['longest_read_ns']:,} ns (model keeps 200,000 ns of history) |",
        f"| Responses returned out of order | **{reg['rd_reordered']:,} reads, {reg['wr_reordered']:,} writes** |",
        f"| Reads with interleaved R beats | **{reg['rd_interleaved']:,}** |",
    ]
    if full:
        lines += [
            f"| Burst coverage (`axi4_full_test`) | **{cov('AXI4 burst')}** |",
            f"| Write-strobe coverage | **{cov('AXI4 write-strobe')}** |",
            f"| Handshake coverage (5 channels + same-clock) | **{cov('AXI4 handshake')}** |",
            f"| Read-interleave coverage | **{cov('AXI4 read-interleave')}** |",
            f"| Read/write race coverage | **{cov('Read/write race')}** |",
        ]
    code = reg.get("code_coverage", {}).get("metrics")
    if code:
        for m in ("line", "branch", "toggle"):
            c = code[m]
            reach = c["points"] - c["excluded"]
            lines.append(f"| RTL {m} coverage (merged) | raw **{c['raw_pct']:.1f} %** ({c['hit']}/{c['points']}), "
                         f"reachable **{c['adj_pct']:.1f} %** ({c['hit']}/{reach}) |")
    if BUG.exists():
        camp = json.loads(BUG.read_text())
        muts = {k: v for k, v in camp.items() if k != "golden" and not k.startswith("_")}
        caught = sum(any(not r["passed"] for r in v["all"]) for v in muts.values())
        dut = [k for k in muts if k.startswith("BUG_")]
        vip = [k for k in muts if k.startswith("TB_BUG_")]
        sb = lambda cfg: sum(any(not r["passed"] and set(r["checkers"]) & {"MEM_SB", "MEM_SB_BEAT", "MEM_SB_WB",
                                                                             "MEM_SB_LEGACY"} for r in v[cfg])
                             for k, v in muts.items() if k in dut)
        lines.append(f"| Injected bugs detected (mutation testing, every checker on) | **{caught} / {len(muts)}** "
                     f"({len(dut)} in the slave, {len(vip)} in the VIP) |")
        lines.append(f"| Slave bugs the scoreboard catches with SVA off | legacy **{sb('legacy')}**, "
                     f"new black-box **{sb('black-box')}**, + white-box **{sb('black+white')}** "
                     f"(of {len(dut)}) |")
    lines += [
        "",
        "Details: [regression summary](docs/results.md) · [mutation campaign](docs/bug_injection.md) · "
        "[before / after](docs/before_after.md) · [bug log](docs/bug_log.md) · "
        "[interview Q&A (zh-TW)](docs/interview_qa_zh_tw.md)",
        "<!-- RESULTS:END -->",
    ]

    readme = ROOT / "README.md"
    text = readme.read_text()
    new = re.sub(r"<!-- RESULTS:START -->.*?<!-- RESULTS:END -->", "\n".join(lines), text, flags=re.S)
    readme.write_text(new)

    # keep a copy of the full regression table in docs/
    (ROOT / "docs" / "results.md").write_text(
        (REG / "summary.md").read_text().replace("# Regression `golden`", "# Regression results")
        + "\nBefore / after this revision: [before_after.md](before_after.md). "
          "Raw evidence (log excerpts, coverage bins, self-tests): [evidence/](evidence/).\n")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
