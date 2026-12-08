# 面試問答（繁體中文）— AXI4 UVM VIP

所有數字都來自實際跑過的 log（`sim/regression/golden/`、`sim/regression/bug_hunt.json`，摘要整理在 `docs/results.md` 和 `docs/bug_injection.md`）。
程式位置寫成「檔案:行號」，對應目前 branch 的版本。

---

## 一分鐘版本（白話）

> 我做了一個 AXI4 master VIP，拿來驗一個故意設計得很難的 AXI4 記憶體 slave：它會打亂不同 ID 的回應順序、交錯讀資料，每個 channel 也都會塞車。
> 最難的是「讀和寫同時發生時，讀回來的值到底對不對」。AXI 沒有規定讀和寫誰先誰後，所以我的 scoreboard 不猜一個答案，而是算出「合法答案的集合」。
> 第一版的集合太寬，我後來收緊成兩層檢查。黑箱那層只看匯流排：一個讀 beat 必須等於「AR 之後、這個 beat 第一次拉 RVALID 之前」某一個時間點的記憶體內容，而且四個 byte 要來自同一個時間點，撕裂讀取（torn read）才抓得到。白箱那層只從 DUT 拿一個訊號 `r_launch`，用來知道它是哪個 clock 讀記憶體，預期值由 testbench 自己算出唯一答案。
> 我用 16 個故意植入的 bug 做 mutation testing，而且把 SVA 關掉再跑一次，證明新的 scoreboard 自己就抓得到舊版漏掉的 bug。

---

## A. Scoreboard / 時間窗

**Q1. 為什麼不直接預測讀資料，要用時間窗？**
AXI4 的讀和寫 channel 之間沒有順序。讀和寫碰在一起時，slave 可以合法地回舊值或新值。如果 scoreboard 只接受一個答案，就只能二選一：假設 slave 的內部時序（換一個 slave 就壞了），或是避免讀寫重疊（真正的 bug 正好藏在重疊裡）。所以我改成算出「所有合法答案」，再檢查讀回的值是不是其中之一。
位置：`tb/env/axi4_mem_scoreboard.sv:1-62`（檔頭說明）

**Q2. 舊版的時間窗哪裡太寬？**
有兩個問題：
1. 上限放在 R handshake。但 beat 一旦拉起 RVALID，資料就必須固定不變（AXI A3.2.1）。所以 beat 在等 RREADY 的這段時間寫進去的值，不可能合法出現在這個 beat 裡，舊版卻會接受。
2. 每個 byte 分開檢查。如果低兩個 byte 是寫入後的值、高兩個 byte 是寫入前的值，單看每個 byte 都合法，所以舊版會放行這種撕裂讀取。

**Q3. 新版怎麼做？**
1. Monitor 記錄每個 R beat 第一次出現 RVALID 的時間。判斷方式：前一個 clock 是 idle，或前一個 clock 剛 handshake 完，就代表這是一個新的 beat。這樣可以分辨「同一個 beat 在等 RREADY」和「連續 back-to-back 的新 beat」。
   位置：`tb/vip/axi4_monitor.sv:158`
2. 時間窗改成 `[t_AR, t_first_RVALID)`。
3. 整個 beat 一起檢查：把窗內這個 word 每一次被寫的時間點都當成候選，任一個時間點的記憶體內容在所有 lane 上都等於讀到的值，才算通過。如果每個 byte 單獨看都合法、但沒有任何一個時間點能同時解釋所有 lane，錯誤訊息會直接標成 `TORN READ`。
   位置：`tb/env/axi4_mem_scoreboard.sv:248`（`check_beat`）

**Q4. 黑箱為什麼還保留 1 個 clock 的容忍？**
寫入剛好發生在 slave 讀記憶體的那個 clock 時，從匯流排看不出 slave 是「先讀後寫」還是「先寫後讀」，這是 slave 自己的設計選擇。黑箱檢查不能假設，所以兩種結果都接受。這個 clock 由白箱檢查負責補上。

**Q5. 白箱 checker 會不會跟 DUT 共用同一個錯誤？**
不會。白箱只從 DUT 拿一個 bit：`r_launch`，也就是「哪一個 clock 讀了記憶體」這個時間。預期值由兩個獨立來源算出：
- 位址：VIP 自己的 `axi4_beat_addr()`，依照 spec 公式寫成，和 RTL 的 `next_addr()` 是分開寫的。另外 SVA 還有第三套 closed-form 實作。
- 資料：scoreboard 自己的寫入歷史，只來自 monitor 在匯流排上看到的 W handshake。

DUT 內部的位址、資料一律不用。
位置：`tb/if/axi4_slave_probe_if.sv`、`tb/tb_top.sv:47`、`tb/env/axi4_mem_scoreboard.sv:325`

**Q6. 怎麼證明取樣時間沒有差一拍（off-by-one）？**
用三個證據：
1. 白箱檢查每一個 beat 的「第一次 RVALID − 讀記憶體的 clock」是否剛好等於 1 個 clock。20 個 run、191,135 個讀 beat，0 次違反。位置：`axi4_mem_scoreboard.sv:337`
2. 自我測試：開啟 `+SB_WB_SELFTEST_WRITE_FIRST`，故意把同一個 clock 的語意反過來（假設先寫後讀），checker **必須**報錯，而且只能在「同一個 clock 又讀又寫」的 beat 上報錯。實測 `axi4_read_wait_test` 是 64/64、`axi4_race_test` 是 15/15，完全吻合。這表示邊界剛好落在正確的那一拍。
3. Log 裡印出前三個實例，例如「AR 871105ns；讀記憶體和 W 都在 883725ns；RVALID 第一次出現在 883735ns；讀到寫入前的值」。

**Q7. 200us 的歷史清理會不會誤刪？**
清理規則：每個 byte 保留 200us 內的所有寫入，再加上 200us 之前的最後一筆。一個讀只需要 AR 之前那一筆以及之後的寫入，所以只要讀的生命週期小於 200us 就安全。每一筆讀都會檢查自己的生命週期，超過會直接報錯，不會默默誤判。實測最長的讀是 49,750ns（full test），反壓測試中是 10,100ns，都遠小於 200us。
位置：`axi4_mem_scoreboard.sv:129-135`、`:211`

---

## B. Coverage

**Q8. Handshake coverage 量了什麼？為什麼要每個 clock 取樣？**
五個 channel 各自量：
- 每個 clock 的 VALID/READY 狀態：idle、READY 先拉、VALID 在等、handshake。
- 每次 handshake 是怎麼發生的：同一拍一起拉、READY 先等、等 READY 之後恢復、連續 back-to-back。
- Stall 長度：1、2–4、5–8、9–16、17 以上。
- 跨 channel：同一個 clock 有幾個 channel 同時 handshake，以及 W+R、AR+R 這類組合。

Burst 層級的 coverage 看不到這些時序，所以要每個 clock 取樣，而且排除 reset 期間。
位置：`tb/vip/axi4_handshake_coverage.sv:78`（`sample`）、`:131`（`cg_multi`）

**Q9. 舊的 coverage 有什麼錯？**
`x_dir_outstanding` 把「讀 outstanding > 4」當成不可能而排除掉。實際上，slot 在最後一個 beat「送出」時就被釋放，但那個 beat 還停在 R 暫存器裡等 RREADY，所以匯流排上可以同時看到 5 筆讀。重新分 bin 之後，連沒修改過的 `axi4_random_test` 都命中 714 次。現在只排除 6–8 筆讀（4 個 slot + 1 個 R 暫存器，最多就是 5）。
位置：`tb/vip/axi4_coverage.sv:76`

**Q10. Toggle coverage 為什麼原始值只有 92.7%？**
沒命中的 116 個點全部是 32-bit 匯流排上物理上不可能翻轉的位元：
- AxSIZE bit 2（20 點）：size ≥ 4 代表 beat 比匯流排還寬，是非法值。
- WRAP mask bit 10–15（96 點）：`((len+1)<<size)-1` 最大只有 1023。

我沒有為了湊 coverage 去改 RTL 位寬，而是把原始值和「排除不可能點之後」的數字都列出來，每一條排除規則都寫明訊號、行號和理由。可達的點是 100%，0 個未解釋的洞。
位置：`scripts/cov_summary.py:22`（排除規則）

**Q11. Line / branch 有沒有什麼坑？**
有。Verilator 5.054 之後 `--coverage-line` 不再產生 branch 點，要另外加 `--coverage-branch`。舊 README 寫的「toggle/branch 92.3%」其實完全沒有 branch 點。現在三種指標分開報告：line 42/42、branch 54/54、toggle 1476/1592（可達點 100%）。

**Q12. AxCACHE 為什麼不隨便亂數？**
保留碼（0100、0101、1000、1001、1100、1101）在 AXI4 是非法的。只在 Table A4-5 定義的 10 種合法編碼裡隨機，SVA M13 也會檢查。這樣補到 toggle，又不會為了 coverage 產生非法激勵。
位置：`tb/vip/axi4_txn.sv:118`、`tb/sva/axi4_protocol_checker.sv:258`

---

## C. Reset

**Q13. 中途 reset 怎麼處理？記憶體要不要清？**
依 DUT 規格：ARESETn 只重置 AXI 協定狀態（queue、slot、輸出），RAM 內容保留，和 SRAM macro 一樣。各元件的處理：
- Driver：結束各 channel thread，把匯流排拉到 idle；等最後一個 clocking-block drive（output skew #1）落地後再 idle 一次，避免 reset 期間 VALID 又被拉高；所有排隊或飛行中的 burst 標成 `aborted` 讓 sequence 繼續往下跑；清空 per-ID FIFO 和 outstanding 計數。
- Monitor：丟掉 per-ID queue，R-beat 計數歸零，透過 `reset_ap` 通知 scoreboard。已經被接受的 W beat 保留，因為 slave 真的寫進去了。
- Scoreboard：保留寫入歷史（RAM 不清），丟掉那些已經 launch 但被 reset 吃掉的 beat。
- SVA：輔助狀態用非同步 reset 清空。

`axi4_reset_test` 做一次 idle reset，再做 4 次帶著 burst 的 reset。每個 seed 讀到 915–1,066 個「reset 前寫入、reset 後讀回」的 byte，全部比對正確。
位置：`tb/vip/axi4_master_driver.sv:56`、`:82`；`tb/vip/axi4_monitor.sv:201`；`tb/env/axi4_mem_scoreboard.sv:143`；`tb/tests/axi4_tests.sv:199`

---

## D. Mutation testing

（數字見 `docs/bug_injection.md`，由 `scripts/bug_hunt.py` 產生。）

**Q14. 怎麼證明是 scoreboard 本身抓到 bug，而不是 SVA？**
同一個 mutant build 跑四種設定：
1. 全部 checker 開啟（正式結果）。
2. `+NO_SVA`，每一個 assertion 在 time 0 就關掉，再分別搭配：
   - 舊版 scoreboard（legacy）
   - 新版黑箱
   - 新版黑箱 + 白箱

SVA 關掉的 run，log 裡必須完全沒有任何 `[AXI4-SVA]` 訊息，結果才算數。正式 regression 一律全部 checker 開啟。

結果：
- 全部 checker 開啟時，16 個 mutant 全部抓到。
- SVA 關掉、只靠 scoreboard 時，14 個 slave mutant 中，舊版抓到 12 個，新版黑箱抓到 14 個。
- 舊版漏掉的兩個是 `BUG_RDATA_REFRESH`（RDATA 在等 RREADY 時被重新讀 RAM）和 `BUG_TORN_READ`（寫入的高半字晚一拍才寫進去）。這兩個 bug 實際改變 master 看到的資料分別 96 次和 23 次，舊版還是全部放行；新版黑箱在 race 和 read-wait 兩個 test 都抓到，錯誤訊息直接寫 `TORN READ (bytes from different instants)`。

我還用編譯期整個拿掉 SVA（`make NO_SVA=1`）重跑一次，偵測結果和觸發次數完全一樣，證明 runtime 關閉的方式沒有殘留影響。
證據：`docs/evidence/scoreboard_old_vs_new.md`

**Q15. 怎麼確定 mutant 真的有被觸發，而不是測資剛好沒碰到？**
新加的 5 個 mutant 在 RTL 裡（只在 `ifdef` 內）會計數兩件事：bug 被觸發幾次（triggered），以及其中真的改變 master 看到的資料幾次（effective）。例如 torn read 必須「新舊高半字不同」才算 effective。另外，`axi4_read_wait_seq` 每次寫入都用 `{4{counter}}`，四個 byte 都和前一次不同，避免新舊值剛好一樣而把錯誤藏起來。
位置：`rtl/axi4_mem_slave.sv:192`（TORN）、`:308`（W_DROP）、`:441`（RDATA_REFRESH）、`:454`（STALE_READ）、`:471`（R_DUP）；`tb/seq/axi4_sequences.sv:176`

**Q16. 為什麼有些 mutant 只在少數 test 被抓到？是不是測試不夠？**
要先看它有沒有真的被觸發。以 `BUG_RDATA_REFRESH` 為例，它被觸發 18,818 次，但只有 96 次真的改變資料：只有「beat 在等 RREADY，同時有人寫同一個 word」時才會改變。這種情況只出現在 race 和 read-wait 兩個 test，所以只有這兩個 test 失敗，這是正確的結果，不是漏抓。

**Q17. 白箱檢查到底多抓了什麼？**
黑箱容許的那一段，白箱都看得到：
- `BUG_STALE_READ`：讀 buffer 沒有被寫入作廢。race test 裡有 6 次回傳的舊值，在時間窗內仍然是合法的，黑箱不能報錯，白箱抓到。
- `BUG_W_DROP`：read-wait test 裡有 27 次寫入被吃掉。但下一次讀之前通常又有新的寫入蓋過，黑箱看起來仍然合法，白箱抓到。

這正是保留兩層檢查的理由：黑箱可以換到別的 slave 重用，白箱負責補上最後那一拍。

---

## E. 限制（被問「還有什麼不足」時）

- 黑箱檢查保留 1 個 clock 的容忍，這是匯流排上本來就看不出來的。白箱可以補上，但它是針對這個 slave 寫的。
- 模型假設寫入在 W handshake 時就生效。如果 slave 有 posted write buffer，要等到 B 才保證生效，時間窗的下限就要改。
- 只有 master VIP，沒有可重用的 slave agent。不支援 exclusive access。
- 同一個 clock 有 5 個 channel 一起 handshake 的情況，每次 full test 只命中 1–2 次，覆蓋得很勉強。
- CI 只跑 Verilator，商用模擬器的 target 沒有驗證過。
