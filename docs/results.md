# Regression results

**16/16 passed** in 133s wall  |  15,544 bursts checked  |  577,080 read bytes checked (22,159 inside read/write race windows)  |  5,039 reads / 461 writes returned out of order, 5,942 reads interleaved

| Test | Seed | Result | Bursts | Read bytes | Race bytes | RD reord. | WR reord. | Interleaved | Burst cov | Race cov | Sim time | Wall |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| axi4_backpressure_test | 1 | PASS | 500 | 4,374 | 10 | 184 | 7 | 198 | 75.3% | 50.0% | 131us | 9.6s |
| axi4_backpressure_test | 2 | PASS | 500 | 3,823 | 0 | 184 | 8 | 204 | 74.7% | 0.0% | 131us | 9.6s |
| axi4_directed_test | 1 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 78.1% | 0.0% | 36us | 0.1s |
| axi4_directed_test | 2 | PASS | 46 | 1,797 | 0 | 0 | 0 | 0 | 78.1% | 0.0% | 34us | 0.1s |
| axi4_full_test | 1 | PASS | 3,946 | 182,283 | 6,846 | 1,286 | 119 | 1,533 | 100.0% | 100.0% | 2ms | 66.5s |
| axi4_full_test | 2 | PASS | 3,946 | 153,718 | 6,779 | 1,254 | 125 | 1,515 | 100.0% | 100.0% | 1ms | 66.3s |
| axi4_long_test | 1 | PASS | 150 | 42,642 | 2,374 | 38 | 0 | 66 | 64.3% | 100.0% | 305us | 4.2s |
| axi4_long_test | 2 | PASS | 150 | 50,329 | 3,098 | 50 | 0 | 76 | 64.3% | 100.0% | 367us | 4.2s |
| axi4_ooo_test | 1 | PASS | 1,000 | 8,806 | 0 | 303 | 22 | 345 | 81.2% | 0.0% | 65us | 7.9s |
| axi4_ooo_test | 2 | PASS | 1,000 | 8,218 | 0 | 293 | 28 | 339 | 81.2% | 0.0% | 62us | 8.1s |
| axi4_race_test | 1 | PASS | 600 | 3,973 | 1,412 | 182 | 15 | 213 | 78.9% | 100.0% | 35us | 10.8s |
| axi4_race_test | 2 | PASS | 600 | 3,606 | 1,283 | 165 | 32 | 207 | 79.2% | 100.0% | 33us | 10.9s |
| axi4_random_test | 1 | PASS | 1,500 | 51,673 | 155 | 530 | 55 | 605 | 100.0% | 50.0% | 530us | 32.8s |
| axi4_random_test | 2 | PASS | 1,500 | 59,250 | 202 | 549 | 46 | 622 | 100.0% | 100.0% | 562us | 32.2s |
| axi4_smoke_test | 1 | PASS | 30 | 219 | 0 | 12 | 2 | 9 | 91.6% | 0.0% | 3us | 0.7s |
| axi4_smoke_test | 2 | PASS | 30 | 572 | 0 | 9 | 2 | 10 | 86.1% | 0.0% | 10us | 0.6s |

## RTL code coverage (merged over all runs)

| RTL file | Lines hit | Line % | Branch/toggle points hit | Point % |
|---|---:|---:|---:|---:|
| axi4_mem_slave.sv | 248/248 | 100.0% | 1551/1680 | 92.3% |
| **total** | 248/248 | **100.0%** | 1551/1680 | **92.3%** |
