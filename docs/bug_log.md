# Bring-up bug log

Real issues found while bringing this environment up on Verilator 5.054, with
the checker or measurement that exposed each one. Deliberately injected
mutants are listed separately in [bug_injection.md](bug_injection.md).

| # | Area | Found by | Symptom | Root cause | Fix |
|---|------|----------|---------|------------|-----|
| 1 | Tool (Verilator 5.054) | First smoke run: `randomize()` failed; then a standalone harness, bisected one constraint at a time | ~20 % of `axi4_txn` randomisations failed although the constraint set is satisfiable | Weighted `dist` placed directly on `addr` **and** `burst` in the same class made the solver fail; removing either `dist` gave 0 failures | All weights moved onto dedicated selector variables (`sel_region`, `sel_burst`, `sel_len`, …) mapped to ranges by implications: 0 / 4000 failures across all four profiles |
| 2 | VIP constraints | Distribution measured in the standalone harness | Burst mix came out FIXED/INCR/WRAP ≈ 16/78/6 % instead of 10/60/30 % | An unconditioned `len dist` (with long-burst buckets) competes with the WRAP (2/4/8/16 beats) and FIXED (≤ 16) legality rules, so the solver avoided WRAP | Length distributions are conditioned on the burst type |
| 3 | SVA checker | `L1_AW_READY` fired in the smoke test | "AWREADY not seen within 64 cycles" | The bound was inherited from an AXI4-Lite checker. Here an AW can legally wait behind four 256-beat bursts, so the property was wrong, not the DUT | Bounds re-derived for this system: ready waits 16 384 cycles, response progress 2 048 cycles |
| 4 | Stimulus quality (VIP + slave) | Monitor statistics, before any mutant was run | Only 5 of 774 writes came back out of order, so write-response reordering (and any BID bug) was barely exercised | (a) smooth random BREADY drained the B queue as fast as it filled; (b) the slave committed to a B response the cycle its slot filled, so nothing younger could overtake it | (a) bursty back-pressure in the driver (occasional 4–24-cycle stalls); (b) random per-response latency in the slave's B path, as the R path already had → 60 / 774 (12×) |
