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
| Regression | **20 / 20 runs pass** (10 tests × 2 seeds, every checker on) |
| Bursts checked | **22,267** |
| Read bytes checked against the memory model | **602,084** (29,726 inside read/write race windows) |
| Read beats with more than one legal value | **9,849** |
| Read beats whose word was written while they waited for RREADY | **651** (the old window would also have accepted the later value here; the new one does not) |
| RAM read beats matched to the exact white-box value | **177,557** (331 read and written on the same clock) |
| Longest read (AR to last beat) | 49,750 ns (model keeps 200,000 ns of history) |
| Responses returned out of order | **6,211 reads, 617 writes** |
| Reads with interleaved R beats | **7,247** |
| Burst coverage (`axi4_full_test`) | **100.0 % / 100.0 % (seeds 1, 2)** |
| Write-strobe coverage | **100.0 % / 100.0 % (seeds 1, 2)** |
| Handshake coverage (5 channels + same-clock) | **100.0 % / 100.0 % (seeds 1, 2)** |
| Read-interleave coverage | **100.0 % / 100.0 % (seeds 1, 2)** |
| Read/write race coverage | **100.0 % / 100.0 % (seeds 1, 2)** |
| RTL line coverage (merged) | raw **100.0 %** (42/42), reachable **100.0 %** (42/42) |
| RTL branch coverage (merged) | raw **100.0 %** (54/54), reachable **100.0 %** (54/54) |
| RTL toggle coverage (merged) | raw **92.7 %** (1476/1592), reachable **100.0 %** (1476/1476) |
| Injected bugs detected (mutation testing, every checker on) | **16 / 16** (14 in the slave, 2 in the VIP) |
| Slave bugs the scoreboard catches with SVA off | legacy **12**, new black-box **14**, + white-box **14** (of 14) |

Details: [regression summary](docs/results.md) · [mutation campaign](docs/bug_injection.md) · [before / after](docs/before_after.md) · [bug log](docs/bug_log.md) · [interview Q&A (zh-TW)](docs/interview_qa_zh_tw.md)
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
- **Black-box + white-box read checking** — AXI gives no ordering between
  reads and writes, so the black-box check accepts *exactly* the legal set: a
  read beat must equal the memory state at **one** instant between the AR
  handshake and the clock RVALID first showed that beat (whole beats, so torn
  reads are caught; data written while a beat waits for RREADY is rejected).
  An optional white-box check uses one probed signal, the slave's `r_launch`,
  to know the exact clock memory was read and demands the unique value —
  computed from the testbench's own write history and address math, never
  from the DUT's data.
- **Bound SVA protocol checker** — master *and* slave rules (stability, WLAST/
  RLAST position, 4 KB, WRAP legality, WSTRB byte lanes, BID/RID legality,
  liveness) driven by its own auxiliary model.
- **Three independent implementations of the burst address math** (RTL
  iterative, VIP from the spec formulas, SVA closed form), so a shared mistake
  cannot mask a bug.
- **Per-clock handshake coverage** on all five channels (VALID/READY states,
  how each handshake was reached, stall lengths 1 … 17+, several channels on
  one clock), sampled outside reset.
- **Reset in the middle of a run** — with the bus idle and with bursts in
  flight: the driver aborts them, the monitor drops its per-ID queues, the
  scoreboard keeps the RAM model (the slave's RAM survives ARESETn).
- **Mutation testing of the DUT *and* the VIP** — 14 slave mutants and 2 VIP
  mutants, run with every checker on and again with SVA off to show what the
  scoreboard catches by itself (old vs new check).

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
- **Second review** (entries 5–9): the read window ended at the R handshake
  and bytes were checked one by one (too permissive); an ignore_bins claimed
  reads never exceed 4 outstanding, but they reach 5 on the bus; and the
  reported "toggle/branch" figure contained no branch points, because
  Verilator 5.054 split `--coverage-branch` out of `--coverage-line`.

## What mutation testing showed ([docs/bug_injection.md](docs/bug_injection.md))

All 16 mutants (14 in the slave, 2 in the VIP) are caught with every checker
on. Each mutant is then re-run on the same build with **SVA switched off**, so
the scoreboard has to catch it alone, once with the old check and once with
the new one:

- **The old scoreboard missed two real read-data bugs that the new one catches
  on its own.** `BUG_RDATA_REFRESH` (RDATA keeps reloading while the beat waits
  for RREADY) and `BUG_TORN_READ` (half of a write lands a clock late) pass the
  old per-byte, handshake-bounded check in every test, although the mutants
  changed the data the master saw 96 and 23 times. The new black-box check
  fails both in the race and read-wait tests (`TORN READ (bytes from different
  instants)`).
- **The white-box check adds what a black box cannot see.** A stale read
  buffer (`BUG_STALE_READ`) that returns a value which was legal a few clocks
  earlier is invisible from the bus; the exact check catches it in the race
  test where the black-box check passes.
- **"Detected" is reported next to "exposed".** The new mutants count, in the
  RTL, how often they fired and how often that changed what the master saw, so
  a passing test is explained (e.g. `BUG_STALE_READ` never fires in the
  read-wait test) rather than hidden.
- **Write-then-read-back tests are blind to symmetric address bugs**
  (`BUG_NARROW_INCR` escapes the directed test), **protocol bugs are caught at
  the source by SVA** (`BUG_B_EARLY`, `BUG_BID` → S3, `BUG_RLAST_EARLY` → S5),
  and **the checker guards the VIP too** (`TB_BUG_4K`, `TB_BUG_STRB` → M5–M9 /
  M11; with SVA off nothing else can catch them, as expected).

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
      COV[burst + handshake<br/>coverage]
    end
    SB[axi4_mem_scoreboard<br/>black-box beat check<br/>+ white-box exact check]
    PM[probe monitor<br/>r_launch time only]
  end
  subgraph HW [tb_top]
    IF{{axi4_if}}
    DUT[[axi4_mem_slave<br/>reorder · interleave · 4 outstanding]]
    SVA[[bound axi4_protocol_checker]]
    PRB{{axi4_slave_probe_if}}
  end
  SEQ --> SQR
  DRV --> IF --> DUT
  IF --> MON
  MON -->|bursts| SB
  MON -->|write beats + time| SB
  MON --> COV
  SVA -.- DUT
  DUT -.->|r_launch| PRB --> PM -->|read clock| SB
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
| `axi4_read_wait_test` | a read and three writes to one word together, RREADY 10 %: beats wait on the bus while their word is written (every write changes all four bytes) |
| `axi4_reset_test` | ARESETn with the bus idle, then four resets with bursts in flight; data written before a reset is read after it |
| `axi4_full_test` | all of the above in 8 phases (coverage closure, see [docs/vplan.md](docs/vplan.md)) |

## Quick start

Prerequisites: Verilator **≥ 5.052** with `z3`, `g++`, `make`, `python3`, `git`
(see the [companion project](https://github.com/robbiewei0618/fp32-axi4lite-uvm#quick-start)
for the Verilator build steps).

```bash
make -C sim deps                                    # pinned UVM 2020.3.1
make -C sim run TEST=axi4_random_test SEED=3        # build (~3 min) + run
python3 scripts/run_regression.py --seeds 3 --cov   # all tests, + RTL coverage
python3 scripts/bug_hunt.py                         # 16 mutant builds, each run 4 ways
make -C sim build BUG=BUG_WRAP_MASK                 # one mutant by hand
make -C sim lint                                    # verilator -Wall on rtl/
```

## Repository layout

```
rtl/                     axi4_pkg, axi4_mem_slave
tb/if/axi4_if.sv         interface with driver / monitor clocking blocks
tb/if/axi4_slave_probe_if.sv  testbench-only r_launch probe + reset control
tb/sva/                  axi4_protocol_checker (bound to the slave)
tb/vip/                  axi4_txn, pipelined master driver, monitor, burst + handshake coverage, agent
tb/env/                  memory scoreboard (black-box + white-box), probe monitor, env
tb/seq/ tb/tests/        sequences and test library
sim/Makefile             Verilator flow (+ Questa / VCS / Xcelium targets, not CI-tested)
scripts/                 run_regression.py, bug_hunt.py, cov_summary.py, func_cov_bins.py, update_readme.py
docs/                    vplan.md, results.md, bug_log.md, bug_injection.md, interview_qa_zh_tw.md
```

## Design notes

- **Why a time window, and why two checks?** A scoreboard that predicts exact
  read data must either assume the slave's internal timing or forbid
  overlapping traffic. The black-box check assumes nothing about the slave: a
  beat may show the memory state of any instant from the AR handshake up to the
  clock its RVALID first rose (after that it is frozen), but one instant for the
  whole beat. That leaves one clock a black box cannot resolve — a write on the
  very clock the slave reads (read-before-write or write-before-read is the
  slave's choice). The white-box check closes it for this slave with a single
  probed time (`r_launch`) and the slave's documented read-before-write rule.
  Timing is verified, not assumed: every beat's RVALID must rise exactly one
  clock after its read, and a self-test that flips the same-clock rule must
  fail on exactly the same-clock beats ([docs/vplan.md](docs/vplan.md)).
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
- **The black-box check is exactly as permissive as AXI.** A read overlapping
  a write may legally return either value, and a write on the clock the slave
  reads is undecidable from the bus (1 clock of tolerance). The white-box check
  is exact but specific to this slave (`r_launch`, read-before-write); a
  different slave needs its own probe or only the black-box check
  (`+NO_WHITEBOX`).
- **Writes are assumed visible from their W handshake.** The model (and this
  slave) has no posted-write buffer; a slave that may delay visibility until
  BRESP would need the lower window bound moved to the B handshake.
- **Reset**: the VIP handles ARESETn with bursts in flight by aborting them
  (sequences see `aborted`); bursts are not replayed. The RAM-retention check
  follows this slave's spec (RAM survives reset).
- **Questa / VCS / Xcelium targets are not exercised by CI**; only Verilator 5.054 is.

## License

MIT. UVM (Apache-2.0) is fetched at build time.
