# Coverage closure with a learned stimulus model

**Question.** After a random test plateaus, can a model that learns from
coverage feedback choose better test settings than re-running the default
random test with new seeds?

**Answer for this design.** Making the stimulus controllable is what closes
coverage: any strategy that varies the constraint knobs reaches 99 % of the
300 bins in about 20 simulations instead of 55, and 100 % in about 31, where
the default test reached 100 % in only 2 of 30 campaigns of 60 simulations.
The learned model is clearly ahead only over the first few simulations
(85.8 % ± 0.4 vs 83.6 % ± 0.6 after 5); from about 10 simulations on it is
within noise of picking settings at random. What it adds beyond that is an
explanation of which knob drives each hole. The sweep itself also found a
watchdog false alarm in the VIP and a stimulus knob that was missing.

![coverage vs simulations](results/coverage_vs_sims.png)

## Setup

| Piece | What it is |
|---|---|
| Test | `axi4_knob_test` (`tb/tests/axi4_tests.sv`): 25 random bursts per simulation, every distribution set by a knob |
| Knobs | burst mix, length bucket, transfer size, address region, READY back-pressure, ID range, race window, 4 KB-edge rate: 8 knobs × 2–3 levels = **576 settings**, plus the default (the `PROF_RANDOM` weights) |
| Coverage | the VIP covergroup (107 bins) + `axi4_closure_coverage` (193 deeper cross bins: burst shape per direction, reordering per burst type, outstanding depth, region × burst, 4 KB edge × size, unaligned × size, read interleave × shape) = **300 bins**, every one hit by at least one simulation |
| Coverage read-back | Verilator `--coverage-user` writes every covergroup bin with a hit count to the coverage file; `ml/sim.py` parses it |
| Simulation cache | 6 seeds × 576 settings + 150 seeds of the default = **3,606 simulations**, 0 failures (about 20 minutes on 2 cores) |

The knob test uses `axi4_knob_txn`, a subclass that replaces the profile
constraints of `axi4_txn`; the legality rules are inherited unchanged, and
the weighted choices are made in procedural code, so no `dist` needs
run-time weights.

## Strategies compared

| Strategy | How it picks the next simulation |
|---|---|
| Default random test | the default setting with a new seed (a seed-only regression) |
| Random knob setting | a setting drawn uniformly from the 576 |
| UCB1 bandit | one arm per setting (577 arms), reward = bins newly covered |
| **Learned model** | for every bin, a Bayesian logistic regression of P(bin hit in one run \| knob levels) on one-hot knob levels; before each run, one posterior draw per still-uncovered bin (Thompson sampling), then the setting with the largest expected number of new bins |

Because the learned model's inputs are knob levels, a run of one setting
teaches it about every setting that shares those levels. The bandit has no
such sharing, so with 577 arms and 60 runs it never gets past trying each arm
once. The model's prior variance (1.0) and warm-up (2 runs) were chosen by
`tune.py` on campaigns with different random streams from the reported ones.

## Results

Replay: every strategy ran 30 campaigns of 60 simulations, drawing each
simulation's coverage from the cache (same runs for every strategy).
Simulations-to-target are medians; campaigns that never reach the target count
as more than 60. Standard errors of the means: about ±0.5 % for coverage after
5 simulations, ±0.3 % after 10, ±0.7 simulations for the mean time to 99 %
(learned 19.6, random settings 20.5, so that difference is not significant).

| Strategy | Coverage after 5 / 10 / 20 sims | Sims to 95 % | Sims to 99 % | Sims to 100 % | Reached 100 % within 60 |
|---|---|---:|---:|---:|---:|
| Default random test | 81.6 / 89.9 / 95.4 % | 19 | 54.5 | > 60 | 2/30 |
| Random knob setting | 83.6 / 94.0 / 98.9 % | 11 | 21 | 31 | 28/30 |
| UCB1 bandit | 83.4 / 94.2 / 98.9 % | 11 | 20.5 | 32.5 | 29/30 |
| **Learned model** | **85.8** / 94.5 / 99.0 % | 11 | 18.5 | 31 | 29/30 |

Live check (`live.py`, no cache): 3 campaigns of 40 simulations each, new
seeds, the model updated after every 4 simulations.

| Strategy | Coverage after 10 / 20 / 40 sims | Sims to 100 % (3 campaigns) |
|---|---|---|
| Default random test | 87.8 / 94.4 / 97.9 % | not reached in 40 |
| Random knob setting | 94.0 / 99.2 / 100 % | 20, 26, 33 |
| Learned model | 95.9 / 99.0 / 100 % | 30, 24, 31 |

### Why the learned model is not much better than random settings

The last few bins are hit by even the best setting only some of the time, so
finishing depends on chance. With 8 knobs a random setting is already a
reasonable setting, and the model has seen only a handful of hits of the
rarest bins when it has to choose. Its advantage is in the first few runs,
where it steers toward settings that open many bins at once. A larger knob
space with more harmful settings would favour the model more; this study did
not test that.

### What the model learned about the hardest bins

Fitted on two runs of every setting. Weights are on the logit scale.

| Bin | Hit rate, default test | Knob levels with the largest weight |
|---|---:|---|
| `x_shape.<READ, FIXED, byte, 2 beats>` | 0.7 % | size=narrow (+2.3), length=short (+0.9), burst=wrapfix (+0.7) |
| `cg_race.cp_old.hit` (read returned the old value during a race) | 1.3 % | length=long (+0.9), window=on (+0.9), burst=incr (+0.5) |
| `x_shape.<READ, FIXED, halfword, 3-4 beats>` | 1.3 % | burst=mix (+1.4), burst=wrapfix (+1.2), length=mixed (+0.8) |
| `x_shape.<WRITE, FIXED, halfword, 5-8 beats>` | 2.0 % | length=long (+1.8), length=mixed (+1.7), size=narrow (+1.1) |
| `x_shape.<WRITE, FIXED, byte, 3-4 beats>` | 3.3 % | size=narrow (+2.3), length=short (+1.8), length=mixed (+0.6) |

Full list: [results/hard_bins.md](results/hard_bins.md).

### What the sweep found

1. **Driver watchdog false alarm** ([bug log #5](../docs/bug_log.md)). The first
   sweep ended 24 of 3,606 simulations with `AXI4_TIMEOUT`, all with heavy
   READY back-pressure and 23 with long bursts. Several interleaved 256-beat
   reads can take more than 5,000 cycles before any burst completes, and the
   watchdog counted only completed bursts as progress. It now counts any
   handshake on any channel; the second sweep had 0 failures.
2. **A missing knob.** In the first sweep the length knob steered only INCR
   bursts; FIXED and WRAP lengths had fixed distributions, so the FIXED-shape
   bins stayed rare under every setting and no knob weight could raise them.
   The length bucket now applies to every burst type. The first sweep's cache
   is kept as `data/cache_v1.jsonl.gz`.

## Limitations

- Replay draws from 6 seeds per setting. A strategy that picks the same
  setting more than 6 times reuses a run, which adds no new bins; this can
  only hurt the strategies that focus, such as the learned model.
- The default setting is not on the knob grid; the model encodes it with the
  nearest grid levels.
- One design, one coverage model, 25 bursts per simulation. The numbers hold
  for this setup only.
- "Reachable" means hit by at least one of the 3,606 simulations; all 300
  bins were.

## Reproduce

```sh
make -C sim build                          # simulator with axi4_knob_test
python3 ml/collect.py                      # 3,606 simulations -> ml/data/cache.jsonl.gz
python3 ml/tune.py                         # model settings, on separate campaigns
python3 ml/experiment.py --budget 60 --reps 30
python3 ml/live.py --budget 40 --batch 4 --reps 3
python3 ml/plot.py                         # results/coverage_vs_sims*.png
```

One knob setting by hand:

```sh
cd sim/build && ./Vtb_top +UVM_TESTNAME=axi4_knob_test +NUM_TXNS=25 +verilator+seed+1 \
  +K_BURST=3,1,3 +K_LEN=5,4,1,0,0 +K_SIZE=4,4,2 +K_BREADY=25 +K_RREADY=25 +K_STALL=8 \
  +verilator+coverage+file+cov.dat
```

| File | Role |
|---|---|
| `knobs.py` | knob levels, the 576-setting grid, one-hot features |
| `sim.py` | runs one simulation, reads the covergroup bins from the coverage file |
| `collect.py` | builds the simulation cache |
| `strategies.py` | the four strategies |
| `experiment.py` | replay campaigns, results, hardest-bin explanations |
| `tune.py` | picks the model's prior variance and warm-up |
| `live.py` | closed-loop run against the simulator |
| `plot.py` | the figure (English and Chinese) |
