# Verification plan — AXI4 VIP + out-of-order memory slave

**Checkers**

| ID | Checker | Kind |
|---|---|---|
| SB-MEM | `axi4_mem_scoreboard`: byte-accurate memory model with per-byte write history; every read byte must equal the value before AR **or** a value written during [AR, R-beat]; BRESP/RRESP per region; ROM contents | reference model |
| MON | `axi4_monitor` structural checks: WLAST/RLAST position, B/R for an ID with nothing outstanding, nothing outstanding at end of test | protocol model |
| DRV | driver response matching + watchdog (`AXI4_TIMEOUT`) | liveness |
| SVA | `axi4_protocol_checker` bound to the slave: M1–M12 master rules, S1–S7 slave rules, L1–L5 liveness, with an independent aux model | assertions |

Three independent implementations of the AXI4 burst address math exist on
purpose — RTL (iterative), VIP (`axi4_beat_addr`, spec formulas) and the SVA
aux model (closed form) — so one shared mistake cannot hide a bug.

## Features

| # | Feature | Stimulus | Checker | Coverage |
|---|---|---|---|---|
| B1 | INCR bursts 1–256 beats | random, `PROF_LONG`, directed 256-beat | SB-MEM, SVA S5 | `x_burst_len` |
| B2 | WRAP 2/4/8/16 beats, start inside the window (address wraps) | random, directed (every size) | SB-MEM, SVA M6 | `cp_wraps`, `x_burst_len` |
| B3 | FIXED bursts (same address every beat, narrow too) | random, directed | SB-MEM | `x_dir_burst_size` |
| B4 | Narrow transfers (1 B, 2 B on a 4 B bus) | random (size dist), directed | SB-MEM, SVA M11 | `cp_size`, `x_dir_burst_size` |
| B5 | Unaligned INCR start (first beat partial) | random, directed | SB-MEM, SVA M11 | `cp_unaligned` |
| B6 | 4 KB rule: bursts end exactly on a boundary, never cross | `end_at_4k` constraint, directed | SVA M7 | `cp_edge_4k` |
| B7 | Partial / sparse WSTRB inside valid lanes | `full_strb_pct` | SB-MEM, SVA M11 | `cp_partial` |
| O1 | Up to 4 outstanding reads, 8 writes in flight | pipelined driver, `max_outstanding` | SB-MEM, MON | `x_dir_outstanding` |
| O2 | Reads of different IDs return out of order | `axi4_ooo_seq`, random | SB-MEM (data follows the right burst) | `x_dir_reordered` |
| O3 | Write responses of different IDs return out of order | random latency in slave + bursty BREADY | MON, SVA S3 | `x_dir_reordered` |
| O4 | Same-ID reads/writes stay in order | same-ID streams in `axi4_ooo_seq` | SB-MEM, MON | — |
| O5 | R beats of different IDs interleaved | slave `INTERLEAVE_EN` | MON, SVA S5 | `x_burst_interleaved`, SVA C1 |
| R1 | Read/write races to the same bytes | `axi4_race_seq` (64-byte windows) | SB-MEM time-window model | `cg_race` old / new value |
| E1 | ROM writes → SLVERR (and ignored), ROM reads → fixed pattern | random (8 % ROM), directed | SB-MEM | `x_dir_region`, SVA C6 |
| E2 | Unmapped → DECERR on B and every R beat | random (8 %), directed | SB-MEM | `x_dir_region`, SVA C7/C8 |
| H1 | VALID/READY: payload stable, back-pressure on every channel | LFSR stalls in slave, random + bursty READY in master | SVA M1–M3, S1–S2 | — |
| H2 | W data before its AW | driver W thread runs ahead | SVA, MON | SVA C9 |

## Sign-off criteria

1. All tests pass on ≥ 2 seeds; no UVM error, no SVA failure.
2. `cg` (burst), `cg_rd` (interleave) and `cg_race` at 100 % in `axi4_full_test`.
3. Every `BUG_*` (DUT) and `TB_BUG_*` (VIP) mutant detected by `scripts/bug_hunt.py`.
4. RTL `verilator -Wall` clean.
