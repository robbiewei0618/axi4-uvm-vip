# Verification plan — AXI4 VIP + out-of-order memory slave

## Checkers

| ID | Checker | Kind | Error ID |
|---|---|---|---|
| SB-BEAT | `axi4_mem_scoreboard` black-box read check: every read **beat** must equal the memory state at **one** instant in `[t_AR, t_first_RVALID)` on all of its byte lanes | reference model (bus only) | `MEM_SB_BEAT` |
| SB-WB | white-box read check (optional, on in this testbench): the slave's `r_launch` gives the exact clock memory was read; expected value = every write accepted strictly before it. Also checks RVALID appears exactly one clock after that read | reference model + 1 timing probe | `MEM_SB_WB` |
| SB-RESP | BRESP / RRESP per region, ROM pattern, beat counts, read lifetime vs history window | reference model | `MEM_SB` |
| SB-LEGACY | the original per-byte check, window `[t_AR, t_R handshake]`; kept only for before/after mutation comparison (`+SB_LEGACY`) | reference model | `MEM_SB_LEGACY` |
| MON | `axi4_monitor`: WLAST/RLAST position, B/R for an ID with nothing outstanding, nothing outstanding at end of test | protocol model | `AXI4_MON` |
| DRV | driver response matching + watchdog | liveness | `AXI4_DRV`, `AXI4_TIMEOUT` |
| SVA | `axi4_protocol_checker` bound to the slave: M1–M13 master rules, S1–S7 slave rules, L1–L5 liveness, own aux model | assertions | `[AXI4-SVA] Mx/Sx/Lx` |

Independence of the expected values:

- **Address**: three separate implementations of the burst address math — RTL
  `next_addr()` (iterative), VIP `axi4_beat_addr()` (spec formulas, used by both
  scoreboard checks) and the SVA aux model (closed form).
- **Data**: the scoreboard's write history, fed only by bus handshakes the
  monitor saw. The white-box probe contributes **one bit, `r_launch`, i.e. a
  time** — never the DUT's address, data or internal state.

### Read-check timing (why the window has no off-by-one)

All monitor and probe samples are clocking-block inputs (`#1step`), stamped with
the edge they precede.

```
ACLK edge        tA          tw=tl                tl+1         th
AR handshake     X
W handshake                  X  (RTL writes RAM on this edge)
r_launch                     X  (R register loads RAM before that write lands)
RVALID seen                                       X (first)    ... X (RREADY)
exact value      = writes with tw <  tl                     (white-box)
black-box window = [tA, t_first_RVALID) = [tA, tl+1clk)     (1 clock of tolerance)
legacy window    = [tA, th]                                 (accepted data written while the beat waited)
```

Evidence (from real runs, `docs/evidence/`):

1. SB-WB checks `t_first_RVALID - t_launch == 1 clock` on every read beat:
   0 violations on all 191,135 read beats of the 20-run regression.
2. Checker self-test `+SB_WB_SELFTEST_WRITE_FIRST` (pretend the slave writes
   before it reads on the same clock) **must fail**, and fails exactly on the
   beats read and written on the same clock: 64 / 64 in `axi4_read_wait_test`,
   15 / 15 in `axi4_race_test` (seed 1). Shifting the boundary by one clock
   is therefore visible; the checker sits on the right edge.
3. Every launch lies inside its black-box window (`t_AR < t_launch < t_first_RVALID`,
   also checked by SB-WB), so the black-box check can never reject a correct
   read of this slave.

## Features

| # | Feature | Stimulus | Checker | Coverage |
|---|---|---|---|---|
| B1 | INCR bursts 1–256 beats | random, `PROF_LONG`, directed 256-beat | SB-BEAT, SVA S5 | `x_burst_len` |
| B2 | WRAP 2/4/8/16 beats, start inside the window | random, directed | SB-BEAT, SVA M6 | `cp_wraps`, `x_burst_len` |
| B3 | FIXED bursts, narrow and unaligned too | random, directed | SB-BEAT | `x_dir_burst_size`, `x_burst_size_align` |
| B4 | Narrow transfers (1 B, 2 B on a 4 B bus) | random, directed | SB-BEAT, SVA M11 | `x_dir_burst_size` |
| B5 | Unaligned start (INCR and FIXED; WRAP must be aligned) | random, directed | SB-BEAT, SVA M6/M11 | `x_burst_size_align` |
| B6 | 4 KB rule: end exactly on a boundary, never cross | `end_at_4k`, directed | SVA M7 | `cp_edge_4k` |
| B7 | WSTRB full / partial / a zero-strobe beat | `full_strb_pct` | SB-BEAT, SVA M11 | `cg_wr.cp_strb`, `x_size_strb` |
| B8 | Every AxCACHE encoding of AXI4 Table A4-5 (reserved codes never driven) | `c_attr` constraint | SVA M13 | `cp_cache`, `x_dir_cache` |
| O1 | Outstanding depth: reads up to **5** on the bus, writes up to 8 | pipelined driver, back-pressure phase | SB, MON | `x_dir_outstanding` (reads 6–8 ignored: 4 slots + 1 R register) |
| O2 | Reads of different IDs return out of order | `axi4_ooo_seq`, random | SB (data follows the right burst) | `x_dir_reordered` |
| O3 | Write responses of different IDs return out of order | slave latency + bursty BREADY | MON, SVA S3 | `x_dir_reordered` |
| O4 | Same-ID reads/writes stay in order | same-ID streams | SB, MON | — |
| O5 | R beats of different IDs interleaved | `INTERLEAVE_EN` | MON, SVA S5 | `x_burst_interleaved`, SVA C1 |
| R1 | Read/write races on the same bytes | `axi4_race_seq` (64-byte windows) | SB-BEAT, SB-WB | `cg_race` old / new |
| R2 | Read beat waiting for RREADY while its word is written | `axi4_read_wait_seq` (distinct full-word values) | SB-BEAT (window ends at first RVALID), SB-WB | late-write beat count |
| R3 | Read and write of one word on the same clock | race, read-wait | SB-WB (read-before-write) | same-clock count |
| E1 | ROM writes → SLVERR (ignored), ROM reads → fixed pattern | random 8 % ROM, directed | SB-RESP | `x_dir_region_resp` |
| E2 | Unmapped → DECERR on B and every R beat | random 8 %, directed | SB-RESP | `x_dir_region_resp`, SVA C7/C8 |
| H1 | VALID/READY on every channel: idle, READY first, VALID waiting, handshake | LFSR stalls in slave, random + bursty READY in master | SVA M1–M3, S1–S2 | `axi4_handshake_coverage` (per channel) |
| H2 | Stall lengths 1, 2–4, 5–8, 9–16, 17+; recovery; back-to-back | as H1 + back-pressure phase | SVA L1–L5 | `cg_stall`, `cg_hs_kind` |
| H3 | Several channels hand shake on one clock (1–5; AW+W, W+B, AR+R, W+R, AW+AR) | concurrent channel threads | — | `cg_multi` |
| H4 | W data before its AW | driver W thread runs ahead | SVA, MON | SVA C9 |
| X1 | ARESETn mid-run, bus idle and with bursts in flight; RAM kept | `axi4_reset_test`, full-test phase 8 | all (driver aborts, monitor drops, SB keeps history) | toggle `aresetn 1→0`, bytes read after reset |

### Handshake coverage: reachability per channel

| Channel | READY driven by | READY first | Stall 17+ | Back-to-back | Notes |
|---|---|---|---|---|---|
| AW | slave (LFSR, AW queue full) | yes: AWREADY does not wait for AWVALID | yes: 4 AWs queued behind long W bursts | yes: addr_delay 0 | |
| W | slave (needs an AW queued and a free B slot) | yes | rare (5–9 per full test): only when all 4 B slots are owed and BREADY stalls | yes | |
| B | master (`bready_pct`, 4–24 clock stalls) | yes: BREADY toggles independently | yes | yes: slave can re-launch B right after a handshake | |
| AR | slave (free read slot, LFSR) | yes | yes: all 4 slots busy | yes | |
| R | master (`rready_pct`, stalls) | yes | yes | yes | |
| same clock | — | — | — | — | 5 channels at once: reachable but rare (1–2 per full test) |

Not binned because AXI forbids it (A3.2.1): VALID dropping before its handshake;
SVA M1–M3 / S1–S2 assert it.

## `axi4_full_test` phases (coverage closure)

| Phase | Stimulus | Job |
|---|---|---|
| 1 directed | `axi4_directed_seq` | every burst type / size / alignment / 4 KB / region corner, written then read back |
| 2 random | 2000 × `PROF_RANDOM` | broad mix incl. every AxCACHE code, ROM and unmapped regions |
| 3 long | 200 × `PROF_LONG` | INCR up to 256 beats, 4 KB-edge endings |
| 4 out of order | `axi4_ooo_seq` + 500 × `PROF_SHORT` | cross-ID reordering, same-ID order, interleaving |
| 5 race | `axi4_race_seq` (600) | reads and writes racing on 64-byte windows |
| 6 back-pressure | BREADY/RREADY 20 %, 6 % stall chance, 500 × `PROF_SHORT` | 5 reads / 6–8 writes in flight, R/B stalls of 17+ clocks |
| 7 read wait | RREADY 10 %, `axi4_read_wait_seq` (100) | beats waiting for RREADY while their word is written |
| 8 resets | idle reset, then a reset with bursts in flight, then race traffic | reset handling everywhere; RAM retained; `aresetn` 1→0 toggle |

## Code coverage policy

Line, branch and toggle are reported separately (`scripts/cov_summary.py`),
**raw** and **reachable**. A point is excluded from *reachable* only by a rule
that names the points, the reason they can never be hit and what enforces that
(listed in the regression summary). Anything else unhit is an open hole.

| Rule | Points | Why |
|---|---:|---|
| AxSIZE bit 2 | 20 | AxSIZE ≥ 4 is a beat wider than the 32-bit bus: illegal, never generated, SVA M8 |
| WRAP mask bits 10–15 | 96 | `((len+1) << size) - 1 ≤ 1023` for every legal burst |

## Sign-off criteria

1. All tests pass on ≥ 2 seeds with **every** checker on; no UVM error, no SVA failure.
2. `cg`, `cg_wr`, `cg_rd`, `cg_race` and the handshake coverage at 100 % in
   `axi4_full_test`; no ignore / illegal bin ever hit (`scripts/func_cov_bins.py`).
3. RTL line and branch 100 %; toggle 100 % of reachable points, 0 open holes.
4. Every `BUG_*` (DUT) and `TB_BUG_*` (VIP) mutant detected; with SVA off,
   the scoreboard alone detects every slave data / response mutant.
5. RTL `verilator -Wall` clean.
