# Regression results

**20/20 passed** in 119s wall  |  22,267 bursts checked  |  602,084 read bytes checked (29,726 inside read/write race windows)  |  6,211 reads / 617 writes returned out of order, 7,247 reads interleaved

Read check: 9,849 beats had more than one legal value, 65,972 beats waited for RREADY and 651 of them had their word written while waiting; 177,557 RAM beats matched the exact white-box value (331 read and written on the same clock); longest read 49,750 ns (history kept 200,000 ns).

| Test | Seed | Result | Bursts | Read bytes | Race beats | Late-write beats | RD reord. | WR reord. | Interleaved | Burst cov | Strobe cov | Handshake cov | Race cov | Sim time | Wall |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| axi4_backpressure_test | 1 | PASS | 500 | 3,974 | 3 | 0 | 159 | 13 | 182 | 80.8% | 100.0% | 95.6% | 50.0% | 123us | 6.6s |
| axi4_backpressure_test | 2 | PASS | 500 | 3,902 | 0 | 0 | 198 | 5 | 217 | 79.1% | 100.0% | 95.0% | 0.0% | 133us | 6.6s |
| axi4_directed_test | 1 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 0 | 69.8% | 95.8% | 68.6% | 0.0% | 36us | 0.1s |
| axi4_directed_test | 2 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 0 | 69.8% | 95.8% | 69.7% | 0.0% | 34us | 0.1s |
| axi4_full_test | 1 | PASS | 5,098 | 172,005 | 1,963 | 105 | 1,601 | 155 | 1,853 | 100.0% | 100.0% | 100.0% | 100.0% | 2ms | 57.3s |
| axi4_full_test | 2 | PASS | 5,099 | 160,716 | 2,223 | 98 | 1,518 | 153 | 1,788 | 100.0% | 100.0% | 100.0% | 100.0% | 2ms | 58.9s |
| axi4_long_test | 1 | PASS | 150 | 51,847 | 1,574 | 4 | 40 | 0 | 75 | 63.1% | 72.2% | 89.4% | 100.0% | 380us | 3.5s |
| axi4_long_test | 2 | PASS | 150 | 44,106 | 818 | 1 | 41 | 0 | 66 | 63.5% | 76.4% | 93.1% | 100.0% | 337us | 3.4s |
| axi4_ooo_test | 1 | PASS | 1,000 | 8,436 | 0 | 0 | 302 | 19 | 351 | 76.1% | 100.0% | 98.3% | 0.0% | 65us | 6.0s |
| axi4_ooo_test | 2 | PASS | 1,000 | 8,241 | 0 | 0 | 308 | 27 | 355 | 81.1% | 100.0% | 99.4% | 0.0% | 62us | 5.3s |
| axi4_race_test | 1 | PASS | 600 | 3,701 | 381 | 37 | 167 | 30 | 192 | 81.3% | 100.0% | 98.9% | 100.0% | 33us | 8.3s |
| axi4_race_test | 2 | PASS | 600 | 3,726 | 398 | 38 | 163 | 25 | 203 | 81.3% | 100.0% | 98.9% | 100.0% | 33us | 8.1s |
| axi4_random_test | 1 | PASS | 1,500 | 57,630 | 455 | 1 | 543 | 60 | 609 | 100.0% | 100.0% | 99.4% | 50.0% | 507us | 20.5s |
| axi4_random_test | 2 | PASS | 1,500 | 53,536 | 274 | 0 | 564 | 41 | 636 | 100.0% | 100.0% | 99.4% | 50.0% | 561us | 20.7s |
| axi4_read_wait_test | 1 | PASS | 1,200 | 1,200 | 262 | 123 | 0 | 0 | 0 | 28.1% | 26.4% | 90.3% | 100.0% | 74us | 0.2s |
| axi4_read_wait_test | 2 | PASS | 1,200 | 1,200 | 274 | 118 | 0 | 0 | 0 | 28.1% | 26.4% | 91.4% | 100.0% | 71us | 0.2s |
| axi4_reset_test | 1 | PASS | 1,009 | 14,738 | 576 | 59 | 321 | 45 | 367 | 100.0% | 100.0% | 99.4% | 100.0% | 134us | 14.8s |
| axi4_reset_test | 2 | PASS | 1,009 | 8,748 | 644 | 67 | 266 | 42 | 336 | 100.0% | 100.0% | 100.0% | 100.0% | 101us | 13.5s |
| axi4_smoke_test | 1 | PASS | 30 | 219 | 0 | 0 | 12 | 2 | 9 | 87.3% | 83.3% | 87.8% | 0.0% | 3us | 0.4s |
| axi4_smoke_test | 2 | PASS | 30 | 565 | 4 | 0 | 8 | 0 | 8 | 80.4% | 91.7% | 89.2% | 50.0% | 9us | 0.6s |

## RTL code coverage (merged over all runs)

| Metric | Points | Hit | Raw | Unreachable (excluded) | Reachable hit |
|---|---:|---:|---:|---:|---:|
| line | 42 | 42 | **100.0%** | 0 | **100.0%** (42/42) |
| branch | 54 | 54 | **100.0%** | 0 | **100.0%** (54/54) |
| toggle | 1592 | 1476 | **92.7%** | 116 | **100.0%** (1476/1476) |

Excluded as unreachable (each point is still counted in *Raw*):

| Rule | Points | Signals | Where | Why it can never be hit |
|---|---:|---|---|---|
| AxSIZE bit 2 | 20 | `arsize[i], awq_size[i][i], awsize[i], rs_size[i][i]` | rtl/axi4_mem_slave.sv:49,74,174,386 | AxSIZE >= 4 means a beat wider than the 32-bit bus: illegal (A3.4.1), never generated (axi4_txn c_legal: size <= 2) and asserted by SVA M5-M9 (M8). The port and the per-slot copies are 3 bits wide because AxSIZE is 3 bits in the spec. |
| WRAP mask bits 10-15 | 96 | `awq_wmask[i][i], rs_wmask[i][i]` | rtl/axi4_mem_slave.sv:176,388 | wrap_mask() = ((len+1) << size) - 1 <= 256*4 - 1 = 1023 for every legal burst, so only bits 0-9 can ever be 1. The register is ADDR_W (16) bits so it can be ANDed with addresses; narrowing it only to please toggle coverage would change the design for no functional reason. |

Open holes (unhit, not explained by a rule): **0**

Before / after this revision: [before_after.md](before_after.md). Raw evidence (log excerpts, coverage bins, self-tests): [evidence/](evidence/).
