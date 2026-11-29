| Strategy | Coverage after 5 / 10 / 20 sims | Sims to 95 % | Sims to 99 % | Sims to 100 % | Reached 100 % within 60 |
|---|---|---:|---:|---:|---:|
| Default random test (same seed-only regression) | 81.6 / 89.9 / 95.4 % | 19 | 54.5 | > 60 | 2/30 |
| Random knob setting per run | 83.6 / 94.0 / 98.9 % | 11 | 21 | 31 | 28/30 |
| UCB1 bandit over the 577 settings | 83.4 / 94.2 / 98.9 % | 11 | 20.5 | 32.5 | 29/30 |
| **Learned model + Thompson sampling** | 85.8 / 94.5 / 99.0 % | 11 | 18.5 | 31 | 29/30 |
