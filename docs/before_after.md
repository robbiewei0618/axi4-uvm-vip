# Before / after: scoreboard tightening, handshake coverage, reset, mutation

"Before" is `main` @ 690ac91, re-run in the same environment before any change
([evidence/baseline_before_change.md](evidence/baseline_before_change.md)).
"After" is this revision ([results.md](results.md), [bug_injection.md](bug_injection.md)).
Verilator 5.054, UVM 2020.3.1, 2 CPU cores.

## Architecture

| Area | Before | After |
|---|---|---|
| Read-data window | per byte, `[t_AR, t_R handshake]` | per **beat**, `[t_AR, t_first_RVALID)`; one instant must explain every lane (torn reads caught) |
| Monitor | handshake time per beat | + first-RVALID time per beat (waiting beat vs back-to-back beats), global R-beat number, reset handling (`reset_ap`) |
| White-box check | — | optional: probed `r_launch` time only; exact expected value from the testbench's own address math and write history; RVALID must rise exactly 1 clock after the read; `+NO_WHITEBOX` turns it off |
| Legacy check | — | the old check kept behind `+SB_LEGACY` for comparison only |
| Reset | power-on only; components had no reset handling | idle and in-flight resets: driver aborts bursts (`aborted`), clears per-ID FIFOs and the outstanding count, idles the bus past the clocking skew; monitor drops queues; scoreboard keeps the RAM model (slave spec: RAM survives ARESETn); probe and monitor restart beat numbering |
| Handshake coverage | — | 5 channels × (VALID/READY state, handshake kind, stall length 1…17+) + same-clock multi-channel group, sampled every clock outside reset |
| Burst coverage | `cp_unaligned` (INCR only), `cp_partial` (partial and zero strobes lumped), `x_dir_region`, outstanding `more = {5+}` with reads ignored | `x_burst_size_align` (FIXED unaligned too), `cg_wr` full / partial / zero-beat × size, `x_dir_region_resp`, outstanding d1–d5 + d6–8 (only reads 6–8 ignored), `x_dir_cache` |
| AxCACHE | fixed 0011 | random over the 10 encodings of AXI4 Table A4-5; SVA M13 rejects reserved codes |
| Full test | 6 stimulus blocks | 8 documented phases (+ back-pressure, read wait, resets) |
| Code coverage | `--coverage-line --coverage-toggle`; one combined "toggle/branch points" figure | + `--coverage-branch`; line / branch / toggle separate, raw and reachable, every exclusion with reason and location, open holes listed |
| Mutation | 11 mutants, SVA always on | 16 mutants (+5 read-data / beat mutants with activation counters), each run 4 ways: all checkers, and SVA off × {legacy, black-box, black+white} |

## Regression (every checker on)

| | Before | After |
|---|---:|---:|
| Tests × seeds | 8 × 2 | 10 × 2 |
| Runs passing | 16 / 16 | 20 / 20 |
| Bursts checked | 15,544 | 22,267 |
| Read bytes checked | 577,080 | 602,084 |
| Read beats checked | — | 191,135 |
| …of which exact white-box match (RAM) | — | 177,557 |
| Beats that waited for RREADY / of those, written while waiting | — | 65,972 / 651 |
| Beats read and written on the same clock | — | 331 |
| Bytes in race windows ¹ | 22,159 | 29,726 |
| Reads / writes out of order | 5,039 / 461 | 6,211 / 617 |
| Interleaved reads | 5,942 | 7,247 |
| Resets mid-run / bytes read after a reset that were written before it | 0 / 0 | 14 / 2,896 |
| Longest read (history kept 200 µs) | — | 49.75 µs |

¹ Not directly comparable: before, a byte counted if a write fell in
`[t_AR, t_handshake]`; after, in the narrower `[t_AR, t_first_RVALID)`.

## Functional coverage (`axi4_full_test`, seeds 1 and 2)

| | Before | After |
|---|---|---|
| Burst `cg` | 100 % | 100 % (new bins: d5 reads, d6–8 writes, 10 AxCACHE codes × dir, alignment × burst × size, region × resp) |
| Write strobes `cg_wr` | (inside `cg`, partial+zero lumped) | 100 % |
| Handshake (5 channels + same-clock) | — | 100 % |
| Read interleave `cg_rd` / race `cg_race` | 100 % / 100 % | 100 % / 100 % |
| Ignore / illegal bins hit | not checked | 0 of 11 ([evidence](evidence/functional_bins_full_test.md)) |

The old `rd_more` ignore bin was wrong: reads reach 5 outstanding on the bus;
the new d5 read bin is hit 714 times in the unchanged `axi4_random_test` alone.

## RTL code coverage (merged over the whole regression)

| Metric | Before (raw) | Before (reachable) | After (raw) | After (reachable) |
|---|---:|---:|---:|---:|
| Line | 94 / 94 ² | 100 % | 42 / 42 = 100 % | 100 % |
| Branch | not collected ³ | — | 54 / 54 = 100 % | 100 % |
| Toggle | 1463 / 1592 = 91.9 % | 1463 / 1476 = 99.1 % (13 holes) | 1476 / 1592 = 92.7 % | 1476 / 1476 = 100 % (0 holes) |

² With `--coverage-branch` the if/else arms move from line points to branch
points, hence 94 → 42 line points. The old README's "248/248 lines" was the
lcov line count of the same data.
³ The old README's "toggle/branch points 1551/1680 = 92.3 %" was 88 line-block
points + 1592 toggle points: Verilator 5.054 no longer emits branch points
without `--coverage-branch`.

The 13 holes closed by stimulus: `aresetn` 1→0 (reset test / phase 8) and 12
AxCACHE bits (legal random encodings). The 116 excluded points (AxSIZE bit 2,
WRAP mask bits 10–15) are physically unreachable on a 32-bit bus and stay
counted in *raw*.

## Mutation testing

| | Before | After |
|---|---|---|
| Mutants | 11 (9 slave, 2 VIP) | 16 (14 slave, 2 VIP) |
| Detected, every checker on | 11 / 11 | 16 / 16 |
| Slave mutants the scoreboard catches with SVA off | not measured | legacy check 12 / 14, new black-box 14 / 14, + white-box 14 / 14 |
| Missed by the old check, caught by the new one (SVA off) | — | `BUG_RDATA_REFRESH` (96 data changes), `BUG_TORN_READ` (23) |
| Only the white-box check catches (in that test) | — | `BUG_STALE_READ` in the race test, `BUG_W_DROP` in the read-wait test |

SVA isolation was checked two ways on `BUG_RDATA_REFRESH`: the run-time switch
`+NO_SVA` and the compile-time `make NO_SVA=1` give identical detections and
identical activation counts ([evidence](evidence/scoreboard_old_vs_new.md)); every
SVA-off run has zero `[AXI4-SVA]` messages.

## Timing verification (no off-by-one)

- RVALID first seen exactly 1 clock after `r_launch`: checked on all 191,135
  read beats, 0 violations.
- Self-test `+SB_WB_SELFTEST_WRITE_FIRST` (wrong same-clock rule on purpose)
  fails on exactly the same-clock beats: 64/64, 64/64 (read wait), 15/15, 19/19
  (race), seeds 1–2 ([evidence](evidence/selftest_write_first.txt)).

## Open issues and limitations

- Black-box check keeps 1 clock of tolerance (a write on the clock the slave
  reads is undecidable from the bus); the white-box check is exact but tied to
  this slave's `r_launch` and read-before-write rule.
- Writes are assumed visible from their W handshake (no posted-write buffer);
  another slave may need the lower window bound at the B handshake.
- With SVA on, Verilator stops at the first assertion failure, so section 1 of
  the mutation report only lists checkers that fired before that.
- `BUG_STALE_READ` is caught by the black-box check only when the stale value
  predates the AR (1 effective event in the suite); in-window staleness needs
  the white-box check.
- Five-channels-on-one-clock is reached only 1–2 times per full test.
- In Verilator's coverage file the five per-channel handshake covergroups share
  one name (merged); per-channel results come from the `[HS_COV]` log lines.
- Reset handling aborts in-flight bursts (no replay); the in-flight reset test
  uses fixed delays (4 points in time), not a random sweep.
- `+verilator+error+limit` is left at its default; commercial-simulator targets
  remain untested in CI.
