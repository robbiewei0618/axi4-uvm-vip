# AXI4 UVM VIP + Out-of-Order Memory Slave

[![CI](https://github.com/robbiewei0618/axi4-uvm-vip/actions/workflows/ci.yml/badge.svg)](https://github.com/robbiewei0618/axi4-uvm-vip/actions/workflows/ci.yml)
![Simulator](https://img.shields.io/badge/simulator-Verilator%205.054-blue)
![UVM](https://img.shields.io/badge/UVM-1800.2--2020.3.1-blue)
![License](https://img.shields.io/badge/license-MIT-green)

A reusable **AXI4 master VIP** in SystemVerilog/UVM, verified against an AXI4
memory slave that is built to be difficult: it reorders responses across IDs,
interleaves read data, throttles every channel and has error regions. Runs on
open-source tools (Verilator 5.054 + Accellera UVM 2020.3.1). The regression
and its coverage are re-run by CI on every push; the mutation campaign on demand.

Companion project: [fp32-axi4lite-uvm](https://github.com/robbiewei0618/fp32-axi4lite-uvm)
(AXI4-Lite + RAL + DPI-C golden model).

<!-- RESULTS:START -->
### Results (generated from the regression / mutation logs by `scripts/update_readme.py`)

| Metric | Value |
|---|---|
| Regression | **16 / 16 runs pass** (8 tests × 2 seeds) |
| Bursts checked | **15,544** |
| Read bytes checked against the memory model | **577,080** (22,159 inside read/write race windows) |
| Responses returned out of order | **5,039 reads, 461 writes** |
| Reads with interleaved R beats | **5,942** |
| Burst coverage (`axi4_full_test`) | **100.0 % / 100.0 % (seeds 1, 2)** |
| Read-interleave coverage | **100.0 % / 100.0 % (seeds 1, 2)** |
| Read/write race coverage | **100.0 % / 100.0 % (seeds 1, 2)** |
| RTL line coverage (merged) | **100.0 %** (248/248) |
| RTL toggle/branch points (merged) | **92.3 %** (1551/1680) |
| Injected bugs detected (mutation testing) | **11 / 11** (9 in the slave, 2 in the VIP) |

Details: [regression summary](docs/results.md) · [mutation campaign](docs/bug_injection.md) · [bring-up bug log](docs/bug_log.md)
<!-- RESULTS:END -->

## Highlights

- **Full AXI4, not Lite** — FIXED / INCR (1–256 beats) / WRAP (2–16 beats),
  narrow transfers, unaligned starts, sparse strobes, multiple outstanding
  transactions, out-of-order responses across IDs, interleaved read data,
  SLVERR / DECERR.
- **Pipelined master driver** — the dispatcher calls `item_done()` immediately
  and five independent channel threads (AW, W, B, AR, R) keep up to 8 bursts
  in flight; responses are matched to the *oldest* outstanding burst of the
  returned ID, which is exactly AXI4's ordering rule.
- **Legal-by-construction stimulus** — the 4 KB rule, WRAP length/alignment and
  FIXED limits are class constraints; per-profile weights (random, short,
  race window, long) sit on selector variables.
- **Time-window memory model** — AXI gives no ordering between reads and
  writes, so for every byte the scoreboard accepts *exactly* the legal set:
  the value before the AR handshake, or any value written while the read was
  in flight. Races become checkable (and covered) instead of being avoided.
- **Bound SVA protocol checker** — master *and* slave rules (stability, WLAST/
  RLAST position, 4 KB, WRAP legality, WSTRB byte lanes, BID/RID legality,
  liveness) driven by its own auxiliary model.
- **Three independent implementations of the burst address math** (RTL
  iterative, VIP from the spec formulas, SVA closed form), so a shared mistake
  cannot mask a bug.
- **Mutation testing of the DUT *and* the VIP** — 9 slave mutants and 2 VIP
  mutants; the bound SVA catches the testbench breaking the protocol too.
- **Coverage-closure study ([ml/](ml/README.md))** — every stimulus distribution
  becomes a knob (576 settings); 3,606 simulations compare a learned per-bin
  hit model with seed-only regression, random settings and a bandit. Varying
  the knobs reaches 100 % of 300 bins in ~31 runs where the default test
  rarely gets there in 60; the model is ahead only over the first few runs,
  but explains which knob drives each hole.

## What the bring-up found ([docs/bug_log.md](docs/bug_log.md))

- **Two Verilator 5.054 `dist` limitations**, each isolated in a standalone
  harness: weighted `dist` on `addr` and `burst` together made ~20 % of
  satisfiable randomisations fail, and an unconditioned length `dist` skewed
  the burst mix to 6 % WRAP instead of 30 %. Fixed by moving every weight onto
  selector variables and conditioning lengths on the burst type.
- **A wrong assertion, not a wrong DUT:** a 64-cycle liveness bound inherited
  from an AXI4-Lite checker fired on legal behaviour (an AW queued behind four
  256-beat bursts). The property was re-derived for this system.
- **Weak stimulus caught by statistics before any bug escaped:** only 5 of 774
  writes came back reordered, so a BID bug would barely have been exercised.
  Bursty back-pressure in the VIP plus random completion latency in the slave
  raised it 12×.

## What mutation testing showed ([docs/bug_injection.md](docs/bug_injection.md))

All 11 mutants are caught, and *where* they are caught is informative:

- **Write-then-read-back tests are blind to symmetric address bugs.**
  `BUG_NARROW_INCR` (narrow INCR steps by the bus width) escapes the directed
  test: the same wrong addresses are used for the write and the read-back, so
  the data comes back intact. It is caught only when the bytes are later read
  with a different size or start address (random, long, race tests).
- **Protocol-level bugs are caught at the source by SVA** (`BUG_B_EARLY`,
  `BUG_BID` → S3, `BUG_RLAST_EARLY` → S5), long before a data mismatch would
  surface; datapath bugs (WRAP / FIXED / narrow addressing, W ordering) by the
  memory model.
- **The checker guards the VIP too:** a master that crosses 4 KB
  (`TB_BUG_4K`) or drives strobes outside the byte lanes (`TB_BUG_STRB`) is
  flagged by M5–M9 / M11.

## Architecture

```mermaid
flowchart LR
  subgraph TEST [uvm_test · axi4_*_test]
    SEQ[sequences<br/>directed · random · long<br/>out-of-order · race]
  end
  subgraph ENV [axi4_env]
    direction TB
    subgraph AG [axi4_agent]
      SQR[sequencer] --> DRV[pipelined driver<br/>AW · W · B · AR · R threads]
      MON[monitor]
      COV[coverage]
    end
    SB[axi4_mem_scoreboard<br/>time-window memory model]
  end
  subgraph HW [tb_top]
    IF{{axi4_if}}
    DUT[[axi4_mem_slave<br/>reorder · interleave · 4 outstanding]]
    SVA[[bound axi4_protocol_checker]]
  end
  SEQ --> SQR
  DRV --> IF --> DUT
  IF --> MON
  MON -->|bursts| SB
  MON -->|write beats + time| SB
  MON --> COV
  SVA -.- DUT
```

### The slave (`rtl/axi4_mem_slave.sv`)

| Feature | Detail |
|---|---|
| Outstanding | 4 writes (AW FIFO) + 4 owed B responses, 4 reads |
| Ordering | B and R reordered across IDs (random choice among the oldest per ID), never within an ID |
| Interleaving | R beats of different IDs interleaved beat-by-beat (`INTERLEAVE_EN`) |
| Latency / throttling | random per-response latency on B and R; LFSR back-pressure on AWREADY / WREADY / ARREADY and gaps in RVALID |
| Memory map | `0x0000–0x9FFF` RAM · `0xA000–0xAFFF` ROM (read pattern, write → SLVERR) · `0xB000–0xFFFF` DECERR |
| Bus | 16-bit address, 32-bit data, 4-bit ID |

## Tests

| Test | What it does |
|---|---|
| `axi4_smoke_test` | 30 random bursts |
| `axi4_directed_test` | every burst type and size, unaligned starts, wrapping WRAPs, 256 beats, bursts ending exactly on 4 KB, ROM / unmapped, each written then read back |
| `axi4_random_test` | broad constrained-random mix (`+NUM_TXNS=N`) |
| `axi4_long_test` | long INCR bursts incl. 256 beats and 4 KB-edge endings |
| `axi4_ooo_test` | long-then-short reads on distinct IDs (overtaking), same-ID streams that must stay ordered |
| `axi4_race_test` | concurrent reads and writes to the same 64-byte windows |
| `axi4_backpressure_test` | 20 % READY with frequent stalls |
| `axi4_full_test` | all of the above in one run (coverage closure) |
| `axi4_knob_test` | 30 bursts whose every distribution is set by `+K_*` knobs, plus deeper cross coverage; used by [ml/](ml/README.md) |

## Quick start

Prerequisites: Verilator **≥ 5.052** with `z3`, `g++`, `make`, `python3`, `git`
(see the [companion project](https://github.com/robbiewei0618/fp32-axi4lite-uvm#quick-start)
for the Verilator build steps).

```bash
make -C sim deps                                    # pinned UVM 2020.3.1
make -C sim run TEST=axi4_random_test SEED=3        # build (~3 min) + run
python3 scripts/run_regression.py --seeds 3 --cov   # all tests, + RTL coverage
python3 scripts/bug_hunt.py                         # 11 mutant builds
make -C sim build BUG=BUG_WRAP_MASK                 # one mutant by hand
make -C sim lint                                    # verilator -Wall on rtl/
```

## Repository layout

```
rtl/                     axi4_pkg, axi4_mem_slave
tb/if/axi4_if.sv         interface with driver / monitor clocking blocks
tb/sva/                  axi4_protocol_checker (bound to the slave)
tb/vip/                  axi4_txn, pipelined master driver, monitor, coverage, agent
tb/env/                  time-window memory scoreboard, env
tb/seq/ tb/tests/        sequences and test library
sim/Makefile             Verilator flow (+ Questa / VCS / Xcelium targets, not CI-tested)
scripts/                 run_regression.py, bug_hunt.py, cov_summary.py, update_readme.py
docs/                    vplan.md, results.md, bug_log.md, bug_injection.md
ml/                      coverage-closure study: knob sweep, strategies, results
```

## Design notes

- **Why a time-window model?** A scoreboard that predicts exact read data must
  either assume the slave's internal timing or forbid overlapping traffic. The
  first is fragile, the second never tests the case where real bugs live. A
  read of byte *b* may legally return its value at the AR handshake or any value
  written to *b* before the R beat; the model checks membership in that set,
  and coverage proves both "old" and "new" outcomes happened.
- **Why match responses to the oldest burst of the ID?** That is the AXI4
  ordering rule, so the driver and monitor never need to know how the slave
  schedules. If a slave broke same-ID ordering, data would be attributed to
  the wrong burst and the memory model would flag it, and it does
  (`BUG_SAME_ID_ORDER`).
- **Verilator specifics.** `UVM_NO_DPI` (no Verilator HDL back-end in stock
  UVM DPI), `+VERBOSITY=` instead of `+UVM_VERBOSITY`, and weights only on
  selector variables (see the bug log).

## Known limitations

- **Master VIP only.** There is no reusable slave agent; the DUT is the slave.
- **No exclusive access.** AxLOCK is held 0 (SVA M12); EXOKAY is never expected.
- **The SVA aux model assumes the slave does not accept W data before its AW**
  (true for this slave). A general-purpose checker would need to buffer early
  W beats, as the monitor already does.
- **The memory model is exactly as permissive as AXI.** A read overlapping an
  in-flight write may legally return either value, so a slave that always
  returned the older value would pass. That is correct behaviour, not a gap,
  but it means read-after-write visibility is enforced only for write beats
  accepted *before* the read's AR handshake.
- **Questa / VCS / Xcelium targets are not exercised by CI**; only Verilator 5.054 is.

## License

MIT. UVM (Apache-2.0) is fetched at build time.
