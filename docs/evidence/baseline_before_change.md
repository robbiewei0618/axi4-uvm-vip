# Baseline (main @ 690ac91) reproduced in this environment, before any change

Command: `python3 scripts/run_regression.py --seeds 2 --cov` on a worktree of main, Verilator 5.054.

**16/16 passed** in 112s wall  |  15,544 bursts checked  |  577,080 read bytes checked (22,159 inside read/write race windows)  |  5,039 reads / 461 writes returned out of order, 5,942 reads interleaved

| Test | Seed | Result | Bursts | Read bytes | Race bytes | RD reord. | WR reord. | Interleaved | Burst cov | Race cov | Sim time | Wall |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| axi4_backpressure_test | 1 | PASS | 500 | 4,374 | 10 | 184 | 7 | 198 | 75.3% | 50.0% | 131us | 8.9s |
| axi4_backpressure_test | 2 | PASS | 500 | 3,823 | 0 | 184 | 8 | 204 | 74.7% | 0.0% | 131us | 8.2s |
| axi4_directed_test | 1 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 78.1% | 0.0% | 36us | 0.1s |
| axi4_directed_test | 2 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 78.1% | 0.0% | 34us | 0.1s |
| axi4_full_test | 1 | PASS | 3,946 | 182,283 | 6,846 | 1,286 | 119 | 1,533 | 100.0% | 100.0% | 2ms | 58.7s |
| axi4_full_test | 2 | PASS | 3,946 | 153,718 | 6,779 | 1,254 | 125 | 1,515 | 100.0% | 100.0% | 1ms | 56.6s |
| axi4_long_test | 1 | PASS | 150 | 42,642 | 2,374 | 38 | 0 | 66 | 64.3% | 100.0% | 305us | 3.1s |
| axi4_long_test | 2 | PASS | 150 | 50,329 | 3,098 | 50 | 0 | 76 | 64.3% | 100.0% | 367us | 3.4s |
| axi4_ooo_test | 1 | PASS | 1,000 | 8,806 | 0 | 303 | 22 | 345 | 81.2% | 0.0% | 65us | 6.0s |
| axi4_ooo_test | 2 | PASS | 1,000 | 8,218 | 0 | 293 | 28 | 339 | 81.2% | 0.0% | 62us | 6.3s |
| axi4_race_test | 1 | PASS | 600 | 3,973 | 1,412 | 182 | 15 | 213 | 78.9% | 100.0% | 35us | 8.7s |
| axi4_race_test | 2 | PASS | 600 | 3,606 | 1,283 | 165 | 32 | 207 | 79.2% | 100.0% | 33us | 11.3s |
| axi4_random_test | 1 | PASS | 1,500 | 51,673 | 155 | 530 | 55 | 605 | 100.0% | 50.0% | 530us | 24.4s |
| axi4_random_test | 2 | PASS | 1,500 | 59,250 | 202 | 549 | 46 | 622 | 100.0% | 100.0% | 562us | 25.9s |
| axi4_smoke_test | 1 | PASS | 30 | 219 | 0 | 12 | 2 | 9 | 91.6% | 0.0% | 3us | 0.5s |
| axi4_smoke_test | 2 | PASS | 30 | 572 | 0 | 9 | 2 | 10 | 86.1% | 0.0% | 10us | 0.5s |

## RTL code coverage (merged over all runs)

| RTL file | Lines hit | Line % | Branch/toggle points hit | Point % |
|---|---:|---:|---:|---:|
| axi4_mem_slave.sv | 248/248 | 100.0% | 1551/1680 | 92.3% |
| **total** | 248/248 | **100.0%** | 1551/1680 | **92.3%** |

## Baseline code coverage re-read with the new scripts/cov_summary.py (same .dat files)

Note: built with --coverage-line --coverage-toggle only, so Verilator 5.054 recorded no branch points.

| Metric | Points | Hit | Raw | Unreachable (excluded) | Reachable hit |
|---|---:|---:|---:|---:|---:|
| line | 94 | 94 | **100.0%** | 0 | **100.0%** (94/94) |
| branch | 0 | 0 | **100.0%** | 0 | **100.0%** (0/0) |
| toggle | 1592 | 1463 | **91.9%** | 116 | **99.1%** (1463/1476) |

Excluded as unreachable (each point is still counted in *Raw*):

| Rule | Points | Signals | Where | Why it can never be hit |
|---|---:|---|---|---|
| AxSIZE bit 2 | 20 | `arsize[i], awq_size[i][i], awsize[i], rs_size[i][i]` | rtl/axi4_mem_slave.sv:36,61,161,325 | AxSIZE >= 4 means a beat wider than the 32-bit bus: illegal (A3.4.1), never generated (axi4_txn c_legal: size <= 2) and asserted by SVA M5-M9 (M8). The port and the per-slot copies are 3 bits wide because AxSIZE is 3 bits in the spec. |
| WRAP mask bits 10-15 | 96 | `awq_wmask[i][i], rs_wmask[i][i]` | rtl/axi4_mem_slave.sv:163,327 | wrap_mask() = ((len+1) << size) - 1 <= 256*4 - 1 = 1023 for every legal burst, so only bits 0-9 can ever be 1. The register is ADDR_W (16) bits so it can be ANDed with addresses; narrowing it only to please toggle coverage would change the design for no functional reason. |

Open holes (unhit, not explained by a rule): **13**
- toggle `aresetn:1->0` at rtl/axi4_mem_slave.sv:29
- toggle `awcache[0]:1->0` at rtl/axi4_mem_slave.sv:41
- toggle `awcache[1]:1->0` at rtl/axi4_mem_slave.sv:41
- toggle `awcache[2]:0->1` at rtl/axi4_mem_slave.sv:41
- toggle `awcache[2]:1->0` at rtl/axi4_mem_slave.sv:41
- toggle `awcache[3]:0->1` at rtl/axi4_mem_slave.sv:41
- toggle `awcache[3]:1->0` at rtl/axi4_mem_slave.sv:41
- toggle `arcache[0]:1->0` at rtl/axi4_mem_slave.sv:66
- toggle `arcache[1]:1->0` at rtl/axi4_mem_slave.sv:66
- toggle `arcache[2]:0->1` at rtl/axi4_mem_slave.sv:66
- toggle `arcache[2]:1->0` at rtl/axi4_mem_slave.sv:66
- toggle `arcache[3]:0->1` at rtl/axi4_mem_slave.sv:66
- toggle `arcache[3]:1->0` at rtl/axi4_mem_slave.sv:66
