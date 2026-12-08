# Old vs new scoreboard with SVA isolated

## 1. Runtime switch (+NO_SVA) vs compile-time removal (make NO_SVA=1), BUG_RDATA_REFRESH, seed 11

Same detections and the same BUG-ACTIVATION counts (= same stimulus) both ways:

```
compile-time NO_SVA | axi4_race_test | legacy | TEST PASSED | ids:  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
compile-time NO_SVA | axi4_race_test | black-box | TEST FAILED | ids: [MEM_SB_BEAT]  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
compile-time NO_SVA | axi4_race_test | black+white | TEST FAILED | ids: [MEM_SB_BEAT] [MEM_SB_WB]  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
compile-time NO_SVA | axi4_read_wait_test | legacy | TEST PASSED | ids:  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
compile-time NO_SVA | axi4_read_wait_test | black-box | TEST FAILED | ids: [MEM_SB_BEAT]  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
compile-time NO_SVA | axi4_read_wait_test | black+white | TEST FAILED | ids: [MEM_SB_BEAT] [MEM_SB_WB]  | SVA msgs: 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
```

## BUG_RDATA_REFRESH (scripts/bug_hunt.py, +NO_SVA)

```
axi4_race_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
axi4_read_wait_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
axi4_race_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
    @ 2525000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0818 read 9d2f530b (lanes 1111), legal beat value(s): 9d7a0fe3 - RD id=5 addr=0818 FIXED len=8 size=4B [interleaved] beat 5
axi4_read_wait_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
    @ 475000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0c00 read 03030303 (lanes 1111), legal beat value(s): 00000000 01010101 - RD id=1 addr=0c00 INCR len=1 size=4B beat 0
axi4_race_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=597 effective=15
    @ 1415000: uvm_test_top.env.sb [MEM_SB_WB] word 0800 read b5da79d1 (lanes 1111), expected exactly 55be12a4 = memory on the clock it was read (1275ns): RD id=e addr=0804 WRAP len=2 size=4B beat 1
axi4_read_wait_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_RDATA_REFRESH triggered=1731 effective=81
    @ 475000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0c00 read 03030303 (lanes 1111), legal beat value(s): 00000000 01010101 - RD id=1 addr=0c00 INCR len=1 size=4B beat 0
```

## BUG_TORN_READ (scripts/bug_hunt.py, +NO_SVA)

```
axi4_race_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=4 effective=2
axi4_read_wait_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=21 effective=21
axi4_race_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=4 effective=2
    @ 7945000: uvm_test_top.env.sb [MEM_SB_BEAT] TORN READ (bytes from different instants): word 0a38 read e572d636 (lanes 1111), legal beat value(s): 00000000 db10008c 9ce6dffd f27c53fd 9bef0ffd eb1fd2fd e57272a5 8187d636 - RD id=b addr=0a
axi4_read_wait_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=21 effective=21
    @ 475000: uvm_test_top.env.sb [MEM_SB_BEAT] TORN READ (bytes from different instants): word 0c00 read 00000101 (lanes 1111), legal beat value(s): 00000000 01010101 - RD id=1 addr=0c00 INCR len=1 size=4B beat 0
axi4_race_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=4 effective=2
    @ 5905000: uvm_test_top.env.sb [MEM_SB_WB] word 0a10 read 000036a7 (lanes 1111), expected exactly 476636a7 = memory on the clock it was read (5825ns): RD id=f addr=0a0f INCR len=8 size=4B [interleaved] beat 1
axi4_read_wait_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_TORN_READ triggered=21 effective=21
    @ 475000: uvm_test_top.env.sb [MEM_SB_BEAT] TORN READ (bytes from different instants): word 0c00 read 00000101 (lanes 1111), legal beat value(s): 00000000 01010101 - RD id=1 addr=0c00 INCR len=1 size=4B beat 0
```

## BUG_STALE_READ (scripts/bug_hunt.py, +NO_SVA)

```
axi4_directed_test_s11_legacy.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=224 effective=1
    @ 895000: uvm_test_top.env.sb [MEM_SB_LEGACY] byte 0012 read 00, not a legal value: RD id=2 addr=0012 INCR len=1 size=2B beat 0
axi4_race_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=59 effective=6
axi4_read_wait_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=0 effective=0
axi4_directed_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=224 effective=1
    @ 895000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0010 read 00000000 (lanes 1100), legal beat value(s): 15190000 - RD id=2 addr=0012 INCR len=1 size=2B beat 0
axi4_race_test_s11_black-box.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=59 effective=6
axi4_read_wait_test_s11_black-box.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=0 effective=0
axi4_directed_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=224 effective=1
    @ 895000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0010 read 00000000 (lanes 1100), legal beat value(s): 15190000 - RD id=2 addr=0012 INCR len=1 size=2B beat 0
axi4_race_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=59 effective=6
    @ 2525000: uvm_test_top.env.sb [MEM_SB_WB] word 0818 read 9d7a0fe3 (lanes 1111), expected exactly 9d2f530b = memory on the clock it was read (2435ns): RD id=5 addr=0818 FIXED len=8 size=4B [interleaved] beat 6
axi4_read_wait_test_s11_black_white.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_STALE_READ triggered=0 effective=0
```

## BUG_W_DROP (scripts/bug_hunt.py, +NO_SVA)

```
axi4_long_test_s11_legacy.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=14 effective=14
    @ 74205000: uvm_test_top.env.sb [MEM_SB_LEGACY] byte 7c58 read 00, not a legal value: RD id=0 addr=7887 INCR len=256 size=4B [reordered] [interleaved] beat 245
axi4_race_test_s11_legacy.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=37 effective=37
    @ 1615000: uvm_test_top.env.sb [MEM_SB_LEGACY] byte 080b read ac, not a legal value: RD id=c addr=080b INCR len=3 size=4B [reordered] beat 0
axi4_random_test_s11_legacy.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=49 effective=49
    @ 56735000: uvm_test_top.env.sb [MEM_SB_LEGACY] byte 6c94 read 00, not a legal value: RD id=2 addr=6c81 INCR len=104 size=4B [interleaved] beat 5
axi4_read_wait_test_s11_legacy.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=27 effective=27
axi4_long_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=14 effective=14
    @ 74205000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 7c58 read 00000000 (lanes 1111), legal beat value(s): 19e5f825 - RD id=0 addr=7887 INCR len=256 size=4B [reordered] [interleaved] beat 245
axi4_race_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=37 effective=37
    @ 1615000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0808 read ac000000 (lanes 1000), legal beat value(s): a5000000 - RD id=c addr=080b INCR len=3 size=4B [reordered] beat 0
axi4_random_test_s11_black-box.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=49 effective=49
    @ 56735000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 6c94 read 00000000 (lanes 1111), legal beat value(s): cd61bae8 - RD id=2 addr=6c81 INCR len=104 size=4B [interleaved] beat 5
axi4_read_wait_test_s11_black-box.log: TEST PASSED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=27 effective=27
axi4_long_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=14 effective=14
    @ 67935000: uvm_test_top.env.sb [MEM_SB_WB] word 5e20 read 3f7e063e (lanes 1111), expected exactly ea99063e = memory on the clock it was read (58995ns): RD id=3 addr=5c02 INCR len=256 size=4B [reordered] [interleaved] beat 136
axi4_race_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=37 effective=37
    @ 1615000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 0808 read ac000000 (lanes 1000), legal beat value(s): a5000000 - RD id=c addr=080b INCR len=3 size=4B [reordered] beat 0
axi4_random_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=49 effective=49
    @ 56735000: uvm_test_top.env.sb [MEM_SB_BEAT]              read data outside its window: word 6c94 read 00000000 (lanes 1111), legal beat value(s): cd61bae8 - RD id=2 addr=6c81 INCR len=104 size=4B [interleaved] beat 5
axi4_read_wait_test_s11_black_white.log: TEST FAILED | SVA msgs 0 | BUG-ACTIVATION BUG_W_DROP triggered=27 effective=27
    @ 1635000: uvm_test_top.env.sb [MEM_SB_WB] word 0c1c read 17171717 (lanes 1111), expected exactly 18181818 = memory on the clock it was read (1625ns): RD id=1 addr=0c1c INCR len=1 size=4B beat 0
```

