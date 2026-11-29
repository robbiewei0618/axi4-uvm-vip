"""Run the knob-driven AXI4 test and read back which coverage bins it hit.

One simulation = one call of axi4_knob_test with a knob setting ("arm") and a
seed. The covergroup bins come from Verilator's coverage file: with
--coverage-user every covergroup bin is written as a point with a hit count.
"""
from __future__ import annotations

import os
import re
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIMV = ROOT / "sim" / "build" / "Vtb_top"

# bins that can never be hit (illegal / ignore bins written to the file)
EXCLUDED = ("exokay", "_illegal", "rd_more")

_LINE = re.compile(r"C '(.*)' (\d+)\s*$")


def read_bins(dat_path: Path) -> dict[str, int]:
    """Hit count of every covergroup bin in a Verilator coverage file."""
    hits: dict[str, int] = {}
    for line in dat_path.read_text(encoding="latin-1").splitlines():
        if "v_covergroup" not in line:
            continue
        match = _LINE.match(line.strip())
        if not match:
            continue
        fields = dict(f.split("\x02", 1) for f in match.group(1).split("\x01") if "\x02" in f)
        name = fields["h"].split("::")[-1]          # e.g. cg.x_burst_len.<wrap,sixteen>
        if name.endswith(EXCLUDED):
            continue
        hits[name] = hits.get(name, 0) + int(match.group(2))
    return hits


def run_one(plusargs: list[str], seed: int, num_txns: int, timeout: int = 300) -> dict:
    """Run one simulation; return {'passed', 'bins': {name: hits}}."""
    with tempfile.TemporaryDirectory() as work:
        dat = Path(work) / "cov.dat"
        cmd = [str(SIMV), "+UVM_TESTNAME=axi4_knob_test", f"+verilator+seed+{seed}",
               "+VERBOSITY=NONE", "+UVM_NO_RELNOTES", f"+NUM_TXNS={num_txns}",
               f"+verilator+coverage+file+{dat}", *plusargs]
        result = subprocess.run(cmd, cwd=work, capture_output=True, text=True, timeout=timeout)
        passed = "TEST PASSED" in result.stdout
        bins = read_bins(dat) if dat.exists() else {}
    return {"passed": passed, "bins": bins}


def run_many(jobs: list[tuple[list[str], int]], num_txns: int, workers: int = 12) -> list[dict]:
    """Run (plusargs, seed) pairs in parallel; results keep the input order."""
    with ThreadPoolExecutor(max_workers=workers) as pool:
        return list(pool.map(lambda job: run_one(job[0], job[1], num_txns), jobs))
