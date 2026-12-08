//=============================================================================
// axi4_protocol_checker.sv
//
// Passive AXI4 protocol checker (ARM IHI 0022) attached with `bind`.
// Checks BOTH sides, so it also guards the UVM VIP's own stimulus.
// An auxiliary model (written independently of the RTL and of the VIP)
// tracks AW order, per-ID read bursts and beat addresses, so that WLAST/RLAST
// placement, WSTRB byte lanes and response-ID legality become simple safety
// properties.
//
//  Master: M1-M3 payload stable until READY   M4 VALIDs low in reset
//          M5 AxBURST != reserved   M6 legal WRAP (len 2/4/8/16, aligned)
//          M7 INCR does not cross 4 KB   M8 AxSIZE <= bus width
//          M9 FIXED <= 16 beats   M10 WLAST on the last beat only
//          M11 WSTRB only in valid byte lanes   M12 no exclusive access
//          M13 AxCACHE is an encoding the spec defines (Table A4-5)
//  Slave:  S1-S2 B/R payload stable until READY   S3 BID only after its
//          last W beat   S4 RID only for an outstanding AR of that ID
//          S5 RLAST on the last beat only   S6 no EXOKAY   S7 VALIDs low in reset
//  Liveness: L1-L3 AW/W/AR READY, L4-L5 B/R progress, within bounds
//=============================================================================
module axi4_protocol_checker #(
  parameter int ID_W     = 4,
  parameter int ADDR_W   = 16,
  parameter int DATA_W   = 32,
  // Bounds are sized for this system: an AW/AR may legally wait behind four
  // 256-beat bursts at 20 % READY, but a channel with responses owed must
  // keep moving. (64 cycles, inherited from the AXI4-Lite checker, fired on
  // legal behaviour during bring-up.)
  parameter int MAX_WAIT = 16384,
  parameter int MAX_IDLE = 2048,
  parameter int QD       = 16        // aux queue depth
)(
  input logic aclk, aresetn,
  input logic awvalid, awready, input logic [ID_W-1:0] awid, input logic [ADDR_W-1:0] awaddr,
  input logic [7:0] awlen, input logic [2:0] awsize, input logic [1:0] awburst, input logic awlock,
  input logic [3:0] awcache, input logic [2:0] awprot, input logic [3:0] awqos,
  input logic wvalid, wready, input logic [DATA_W-1:0] wdata, input logic [DATA_W/8-1:0] wstrb,
  input logic wlast,
  input logic bvalid, bready, input logic [ID_W-1:0] bid, input logic [1:0] bresp,
  input logic arvalid, arready, input logic [ID_W-1:0] arid, input logic [ADDR_W-1:0] araddr,
  input logic [7:0] arlen, input logic [2:0] arsize, input logic [1:0] arburst, input logic arlock,
  input logic [3:0] arcache, input logic [2:0] arprot, input logic [3:0] arqos,
  input logic rvalid, rready, input logic [ID_W-1:0] rid, input logic [DATA_W-1:0] rdata,
  input logic [1:0] rresp, input logic rlast
);
  localparam int SB  = DATA_W / 8;
  localparam int NID = 1 << ID_W;
  localparam int QW  = $clog2(QD);

  //---------------------------------------------------------------------------
  // closed-form burst address / lane math (spec A3.4.1)
  //---------------------------------------------------------------------------
  function automatic logic [ADDR_W-1:0] beat_addr(logic [ADDR_W-1:0] start, logic [2:0] size,
                                                  logic [7:0] len, logic [1:0] burst, int n);
    int unsigned nb    = 1 << size;
    int unsigned total = nb * (int'(len) + 1);
    int unsigned al    = (int'(start) / nb) * nb;
    int unsigned lower, a;
    case (burst)
      2'b00:   return start;
      2'b10: begin
        lower = (int'(start) / total) * total;
        a     = int'(start) + n * nb;
        if (a >= lower + total) a -= total;
        return ADDR_W'(a);
      end
      default: return (n == 0) ? start : ADDR_W'(al + n * nb);
    endcase
  endfunction

  function automatic logic [SB-1:0] lane_mask(logic [ADDR_W-1:0] a, logic [2:0] size);
    int unsigned nb = 1 << size;
    int unsigned lo = int'(a) % SB;
    int unsigned hi = ((int'(a) / nb) * nb + nb - 1) % SB;
    lane_mask = '0;
    for (int i = 0; i < SB; i++) if (i >= lo && i <= hi) lane_mask[i] = 1'b1;
  endfunction

  function automatic logic legal_ax(logic [ADDR_W-1:0] a, logic [7:0] len, logic [2:0] size,
                                    logic [1:0] burst);
    int unsigned nb = 1 << size;
    int unsigned al = (int'(a) / nb) * nb;
    legal_ax = 1'b1;
    if (burst == 2'b11)                                   legal_ax = 1'b0;
    if (nb > SB)                                          legal_ax = 1'b0;
    if (burst == 2'b10 && !(len inside {8'd1, 8'd3, 8'd7, 8'd15})) legal_ax = 1'b0;
    if (burst == 2'b10 && (int'(a) % nb) != 0)            legal_ax = 1'b0;
    if (burst == 2'b00 && len > 8'd15)                    legal_ax = 1'b0;
    if (burst == 2'b01 && (al % 4096) + (int'(len) + 1) * nb > 4096) legal_ax = 1'b0;
  endfunction

  // AxCACHE codes defined by AXI4 Table A4-5 (others are reserved)
  function automatic logic cache_legal(logic [3:0] c);
    return c inside {4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0110,
                     4'b0111, 4'b1010, 4'b1011, 4'b1110, 4'b1111};
  endfunction

  //---------------------------------------------------------------------------
  // handshakes
  //---------------------------------------------------------------------------
  logic aw_hs, w_hs, b_hs, ar_hs, r_hs;
  assign aw_hs = awvalid && awready;
  assign w_hs  = wvalid  && wready;
  assign b_hs  = bvalid  && bready;
  assign ar_hs = arvalid && arready;
  assign r_hs  = rvalid  && rready;

  //---------------------------------------------------------------------------
  // aux: AW queue (W data follows AW order) and per-ID write completion
  //---------------------------------------------------------------------------
  logic [ID_W-1:0]   awq_id    [QD];
  logic [ADDR_W-1:0] awq_addr  [QD];
  logic [7:0]        awq_len   [QD];
  logic [2:0]        awq_size  [QD];
  logic [1:0]        awq_burst [QD];
  logic [QW-1:0]     awq_rp, awq_wp;
  logic [QW:0]       awq_cnt;
  logic [7:0]        w_beat;
  int unsigned       wdone [NID];
  int unsigned       bdone [NID];

  logic              w_known, w_exp_last;
  logic [SB-1:0]     w_lanes;
  assign w_known    = (awq_cnt != 0);
  assign w_exp_last = (w_beat == awq_len[awq_rp]);
  assign w_lanes    = lane_mask(beat_addr(awq_addr[awq_rp], awq_size[awq_rp], awq_len[awq_rp],
                                          awq_burst[awq_rp], int'(w_beat)), awq_size[awq_rp]);

  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      awq_rp <= '0; awq_wp <= '0; awq_cnt <= '0; w_beat <= '0;
      for (int i = 0; i < NID; i++) begin wdone[i] <= 0; bdone[i] <= 0; end
    end else begin
      if (aw_hs) begin
        awq_id[awq_wp] <= awid;   awq_addr[awq_wp] <= awaddr; awq_len[awq_wp] <= awlen;
        awq_size[awq_wp] <= awsize; awq_burst[awq_wp] <= awburst;
        awq_wp <= awq_wp + 1'b1;
      end
      if (w_hs && w_known) begin
        if (w_exp_last) begin
          w_beat <= '0;
          awq_rp <= awq_rp + 1'b1;
          wdone[awq_id[awq_rp]] <= wdone[awq_id[awq_rp]] + 1;
        end else begin
          w_beat <= w_beat + 1'b1;
        end
      end
      awq_cnt <= awq_cnt + (QW+1)'(aw_hs) - (QW+1)'(w_hs && w_known && w_exp_last);
      if (b_hs) bdone[bid] <= bdone[bid] + 1;
    end
  end

  //---------------------------------------------------------------------------
  // aux: per-ID read burst queues
  //---------------------------------------------------------------------------
  logic [7:0]    arq_len [NID][QD];
  logic [QW-1:0] arq_rp  [NID];
  logic [QW-1:0] arq_wp  [NID];
  logic [QW:0]   arq_cnt [NID];
  logic [7:0]    r_beat  [NID];
  logic          r_known, r_exp_last;
  assign r_known    = (arq_cnt[rid] != 0);
  assign r_exp_last = (r_beat[rid] == arq_len[rid][arq_rp[rid]]);

  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      for (int i = 0; i < NID; i++) begin
        arq_rp[i] <= '0; arq_wp[i] <= '0; arq_cnt[i] <= '0; r_beat[i] <= '0;
      end
    end else begin
      if (ar_hs) begin
        arq_len[arid][arq_wp[arid]] <= arlen;
        arq_wp[arid] <= arq_wp[arid] + 1'b1;
      end
      if (r_hs && r_known) begin
        if (rlast) begin
          r_beat[rid] <= '0;
          arq_rp[rid] <= arq_rp[rid] + 1'b1;
        end else begin
          r_beat[rid] <= r_beat[rid] + 1'b1;
        end
      end
      for (int i = 0; i < NID; i++)
        arq_cnt[i] <= arq_cnt[i] + (QW+1)'(ar_hs && arid == ID_W'(i))
                                 - (QW+1)'(r_hs && r_known && rlast && rid == ID_W'(i));
    end
  end

  //---------------------------------------------------------------------------
  // aux: wait / idle counters
  //---------------------------------------------------------------------------
  int unsigned aw_wait, w_wait, ar_wait, b_idle, r_idle;
  logic        rd_outstanding, wr_owed;
  always_comb begin
    rd_outstanding = 1'b0;
    wr_owed        = 1'b0;
    for (int i = 0; i < NID; i++) begin
      if (arq_cnt[i] != 0)     rd_outstanding = 1'b1;
      if (wdone[i] > bdone[i]) wr_owed        = 1'b1;
    end
  end
  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      aw_wait <= 0; w_wait <= 0; ar_wait <= 0; b_idle <= 0; r_idle <= 0;
    end else begin
      aw_wait <= (awvalid && !awready) ? aw_wait + 1 : 0;
      w_wait  <= (wvalid  && !wready)  ? w_wait  + 1 : 0;
      ar_wait <= (arvalid && !arready) ? ar_wait + 1 : 0;
      b_idle  <= (wr_owed && !b_hs)        ? b_idle + 1 : 0;
      r_idle  <= (rd_outstanding && !r_hs) ? r_idle + 1 : 0;
    end
  end

  // +NO_SVA (mutation ablation only): every assertion in the design is
  // switched off at time 0, to show what the scoreboard and monitor catch on
  // their own. Regressions never use it. (make NO_SVA=1 removes the checker
  // at compile time instead; both give the same detections.)
  initial if ($test$plusargs("NO_SVA")) begin
    $assertoff;
    $display("NOTE: protocol checker assertions switched off (+NO_SVA)");
  end

  //---------------------------------------------------------------------------
  // master rules
  //---------------------------------------------------------------------------
  M1_AW_STABLE: assert property (@(posedge aclk) disable iff (!aresetn)
    (awvalid && !awready) |=> (awvalid && $stable({awid, awaddr, awlen, awsize, awburst,
                                                   awlock, awcache, awprot, awqos})))
    else $error("[AXI4-SVA] M1: AW payload changed or AWVALID dropped before AWREADY");
  M2_W_STABLE: assert property (@(posedge aclk) disable iff (!aresetn)
    (wvalid && !wready) |=> (wvalid && $stable({wdata, wstrb, wlast})))
    else $error("[AXI4-SVA] M2: W payload changed or WVALID dropped before WREADY");
  M3_AR_STABLE: assert property (@(posedge aclk) disable iff (!aresetn)
    (arvalid && !arready) |=> (arvalid && $stable({arid, araddr, arlen, arsize, arburst,
                                                   arlock, arcache, arprot, arqos})))
    else $error("[AXI4-SVA] M3: AR payload changed or ARVALID dropped before ARREADY");
  M4_MASTER_RESET: assert property (@(posedge aclk) !aresetn |-> !(awvalid || wvalid || arvalid))
    else $error("[AXI4-SVA] M4: master VALID asserted during reset");
  M5_M9_AW_LEGAL: assert property (@(posedge aclk) disable iff (!aresetn)
    awvalid |-> legal_ax(awaddr, awlen, awsize, awburst))
    else $error("[AXI4-SVA] M5-M9: illegal AW burst addr=%h len=%0d size=%0d burst=%0d",
                awaddr, awlen, awsize, awburst);
  M5_M9_AR_LEGAL: assert property (@(posedge aclk) disable iff (!aresetn)
    arvalid |-> legal_ax(araddr, arlen, arsize, arburst))
    else $error("[AXI4-SVA] M5-M9: illegal AR burst addr=%h len=%0d size=%0d burst=%0d",
                araddr, arlen, arsize, arburst);
  M10_WLAST: assert property (@(posedge aclk) disable iff (!aresetn)
    (w_hs && w_known) |-> (wlast == w_exp_last))
    else $error("[AXI4-SVA] M10: WLAST=%0b on beat %0d of a %0d-beat burst",
                wlast, w_beat, awq_len[awq_rp] + 1);
  M11_WSTRB_LANES: assert property (@(posedge aclk) disable iff (!aresetn)
    (w_hs && w_known) |-> ((wstrb & ~w_lanes) == '0))
    else $error("[AXI4-SVA] M11: WSTRB %b outside valid lanes %b", wstrb, w_lanes);
  M12_NO_EXCLUSIVE: assert property (@(posedge aclk) disable iff (!aresetn)
    (awvalid |-> !awlock) and (arvalid |-> !arlock))
    else $error("[AXI4-SVA] M12: exclusive access not supported by this system");
  M13_CACHE_LEGAL: assert property (@(posedge aclk) disable iff (!aresetn)
    (awvalid |-> cache_legal(awcache)) and (arvalid |-> cache_legal(arcache)))
    else $error("[AXI4-SVA] M13: reserved AxCACHE encoding aw=%b ar=%b", awcache, arcache);

  //---------------------------------------------------------------------------
  // slave rules
  //---------------------------------------------------------------------------
  S1_B_STABLE: assert property (@(posedge aclk) disable iff (!aresetn)
    (bvalid && !bready) |=> (bvalid && $stable({bid, bresp})))
    else $error("[AXI4-SVA] S1: B payload changed or BVALID dropped before BREADY");
  S2_R_STABLE: assert property (@(posedge aclk) disable iff (!aresetn)
    (rvalid && !rready) |=> (rvalid && $stable({rid, rdata, rresp, rlast})))
    else $error("[AXI4-SVA] S2: R payload changed or RVALID dropped before RREADY");
  S3_B_AFTER_LAST_W: assert property (@(posedge aclk) disable iff (!aresetn)
    bvalid |-> (wdone[bid] > bdone[bid]))
    else $error("[AXI4-SVA] S3: BVALID for ID %0h with no completed write burst", bid);
  S4_RID_OUTSTANDING: assert property (@(posedge aclk) disable iff (!aresetn)
    rvalid |-> r_known)
    else $error("[AXI4-SVA] S4: RVALID for ID %0h with no outstanding read", rid);
  S5_RLAST: assert property (@(posedge aclk) disable iff (!aresetn)
    (r_hs && r_known) |-> (rlast == r_exp_last))
    else $error("[AXI4-SVA] S5: RLAST=%0b on beat %0d of a %0d-beat burst (ID %0h)",
                rlast, r_beat[rid], arq_len[rid][arq_rp[rid]] + 1, rid);
  S6_NO_EXOKAY: assert property (@(posedge aclk) disable iff (!aresetn)
    (bvalid |-> bresp != 2'b01) and (rvalid |-> rresp != 2'b01))
    else $error("[AXI4-SVA] S6: EXOKAY without an exclusive access");
  S7_SLAVE_RESET: assert property (@(posedge aclk) !aresetn |-> !(bvalid || rvalid))
    else $error("[AXI4-SVA] S7: slave VALID asserted during reset");

  //---------------------------------------------------------------------------
  // bounded liveness
  //---------------------------------------------------------------------------
  L1_AW_READY: assert property (@(posedge aclk) disable iff (!aresetn) aw_wait < MAX_WAIT)
    else $error("[AXI4-SVA] L1: AWREADY not seen within %0d cycles", MAX_WAIT);
  L2_W_READY:  assert property (@(posedge aclk) disable iff (!aresetn) w_wait < MAX_WAIT)
    else $error("[AXI4-SVA] L2: WREADY not seen within %0d cycles", MAX_WAIT);
  L3_AR_READY: assert property (@(posedge aclk) disable iff (!aresetn) ar_wait < MAX_WAIT)
    else $error("[AXI4-SVA] L3: ARREADY not seen within %0d cycles", MAX_WAIT);
  L4_B_PROGRESS: assert property (@(posedge aclk) disable iff (!aresetn) b_idle < MAX_IDLE)
    else $error("[AXI4-SVA] L4: write response owed but none for %0d cycles", MAX_IDLE);
  L5_R_PROGRESS: assert property (@(posedge aclk) disable iff (!aresetn) r_idle < MAX_IDLE)
    else $error("[AXI4-SVA] L5: read outstanding but no R beat for %0d cycles", MAX_IDLE);

  //---------------------------------------------------------------------------
  // protocol scenario coverage
  //---------------------------------------------------------------------------
  logic          last_r_valid, last_r_last;
  logic [ID_W-1:0] last_r_id;
  always_ff @(posedge aclk or negedge aresetn)
    if (!aresetn) begin last_r_valid <= 0; last_r_last <= 0; last_r_id <= '0; end
    else if (r_hs) begin last_r_valid <= 1; last_r_last <= rlast; last_r_id <= rid; end

  C1_R_INTERLEAVE: cover property (@(posedge aclk) disable iff (!aresetn)
    r_hs && last_r_valid && !last_r_last && rid != last_r_id);
  C2_WRAP_BURST:   cover property (@(posedge aclk) disable iff (!aresetn) aw_hs && awburst == 2'b10);
  C3_FIXED_BURST:  cover property (@(posedge aclk) disable iff (!aresetn) ar_hs && arburst == 2'b00);
  C4_NARROW_W:     cover property (@(posedge aclk) disable iff (!aresetn)
    w_hs && w_known && awq_size[awq_rp] < 3'd2);
  C5_MAX_LEN:      cover property (@(posedge aclk) disable iff (!aresetn) ar_hs && arlen == 8'hFF);
  C6_B_SLVERR:     cover property (@(posedge aclk) disable iff (!aresetn) b_hs && bresp == 2'b10);
  C7_B_DECERR:     cover property (@(posedge aclk) disable iff (!aresetn) b_hs && bresp == 2'b11);
  C8_R_DECERR:     cover property (@(posedge aclk) disable iff (!aresetn) r_hs && rresp == 2'b11);
  C9_W_BEFORE_AW:  cover property (@(posedge aclk) disable iff (!aresetn) wvalid && !w_known);

endmodule : axi4_protocol_checker
