//=============================================================================
// axi4_mem_slave.sv
//
// AXI4 memory slave built to stress a verification environment:
//   * FIXED / INCR (up to 256 beats) / WRAP (2,4,8,16 beats) bursts
//   * narrow transfers (AxSIZE < bus width) and unaligned INCR start
//   * up to MAX_OUT outstanding writes and MAX_OUT outstanding reads
//   * write responses and read data REORDERED across IDs (in order per ID)
//   * read data beats of different IDs INTERLEAVED (INTERLEAVE_EN)
//   * random per-read latency and pseudo-random READY / RVALID throttling
//   * RAM / ROM (write -> SLVERR) / unmapped (DECERR) regions
//
//   * random per-response latency on both B and R, so a younger response
//     can genuinely overtake an older one of a different ID
//
// The address-generation logic here is deliberately written independently
// of the testbench's (tb/vip/axi4_txn.sv) so a shared mistake cannot mask a
// bug. BUG_* defines inject mutants for scripts/bug_hunt.py.
//
// Read/write timing (what the testbench's read check relies on): on the
// clock r_launch is high the R register loads mem_read(); RAM writes from a
// W handshake on that same clock land after it (read-before-write). RVALID
// is seen high from the next clock on and RDATA is frozen until RREADY.
//
// Reset: ARESETn clears the AXI protocol state (queues, slots, outputs,
// LFSR); RAM contents are KEPT, like an SRAM macro without a clear port.
//
// Mutation bookkeeping: the newer BUG_* mutants count, in simulation only,
// how often the bug was triggered and how often that changed the data the
// master sees, and print it as "BUG-ACTIVATION ..." at the end - so a mutant
// that survives can be told apart from one the tests never exposed.
//=============================================================================
module axi4_mem_slave
  import axi4_pkg::*;
#(
  parameter bit STALL_EN      = 1'b1,
  parameter bit INTERLEAVE_EN = 1'b1,
  parameter int MAX_OUT       = 4,
  parameter int RAM_WORDS     = 10240   // 40 KB
)(
  input  logic              aclk,
  input  logic              aresetn,
  // write address
  input  logic              awvalid,
  output logic              awready,
  input  logic [ID_W-1:0]   awid,
  input  logic [ADDR_W-1:0] awaddr,
  input  logic [7:0]        awlen,
  input  logic [2:0]        awsize,
  input  logic [1:0]        awburst,
  /* verilator coverage_off */  // exclusive access unsupported: held 0 (SVA M12)
  input  logic              awlock,
  /* verilator coverage_on */
  input  logic [3:0]        awcache,
  input  logic [2:0]        awprot,
  input  logic [3:0]        awqos,
  // write data
  input  logic              wvalid,
  output logic              wready,
  input  logic [DATA_W-1:0] wdata,
  input  logic [STRB_W-1:0] wstrb,
  input  logic              wlast,
  // write response
  output logic              bvalid,
  input  logic              bready,
  output logic [ID_W-1:0]   bid,
  output logic [1:0]        bresp,
  // read address
  input  logic              arvalid,
  output logic              arready,
  input  logic [ID_W-1:0]   arid,
  input  logic [ADDR_W-1:0] araddr,
  input  logic [7:0]        arlen,
  input  logic [2:0]        arsize,
  input  logic [1:0]        arburst,
  /* verilator coverage_off */  // exclusive access unsupported: held 0 (SVA M12)
  input  logic              arlock,
  /* verilator coverage_on */
  input  logic [3:0]        arcache,
  input  logic [2:0]        arprot,
  input  logic [3:0]        arqos,
  // read data
  output logic              rvalid,
  input  logic              rready,
  output logic [ID_W-1:0]   rid,
  output logic [DATA_W-1:0] rdata,
  output logic [1:0]        rresp,
  output logic              rlast
);

  localparam int SW = $clog2(MAX_OUT);

  //===========================================================================
  // helpers
  //===========================================================================
  // address of the beat after 'a' (AXI4 spec A3.4.1)
  function automatic logic [ADDR_W-1:0] next_addr(logic [ADDR_W-1:0] a, logic [2:0] size,
                                                  logic [1:0] burst, logic [ADDR_W-1:0] wmask);
    logic [ADDR_W-1:0] nb, inc;
`ifdef BUG_NARROW_INCR
    nb  = (burst == BURST_INCR) ? ADDR_W'(STRB_W) : (ADDR_W'(1) << size); // BUG: bus-width step
`else
    nb  = ADDR_W'(1) << size;
`endif
    inc = (a & ~(nb - 1'b1)) + nb;                   // aligned + one transfer
    unique case (burst)
`ifdef BUG_FIXED_AS_INCR
      BURST_FIXED: next_addr = inc;                   // BUG: FIXED increments
`else
      BURST_FIXED: next_addr = a;
`endif
      BURST_WRAP:  next_addr = (a & ~wmask) | (inc & wmask);
      default:     next_addr = inc;
    endcase
  endfunction

  // WRAP window mask: (beats * bytes) - 1, both powers of two
  function automatic logic [ADDR_W-1:0] wrap_mask(logic [7:0] len, logic [2:0] size);
`ifdef BUG_WRAP_MASK
    wrap_mask = ((ADDR_W'(len) + 1'b1) << size >> 1) - 1'b1;   // BUG: window halved
`else
    wrap_mask = ((ADDR_W'(len) + 1'b1) << size) - 1'b1;
`endif
  endfunction

  function automatic logic [1:0] region_resp(logic [ADDR_W-1:0] a, logic is_write);
    if (a < RAM_END)      region_resp = RESP_OKAY;
    else if (a < ROM_END) region_resp = is_write ? RESP_SLVERR : RESP_OKAY;
`ifdef BUG_DECERR
    else                  region_resp = RESP_OKAY;                // BUG: no decode error
`else
    else                  region_resp = RESP_DECERR;
`endif
  endfunction

  function automatic logic [7:0] rom_byte(logic [ADDR_W-1:0] a);
    rom_byte = a[7:0] ^ a[15:8] ^ 8'h5A;
  endfunction

  //===========================================================================
  // back-pressure generator
  //===========================================================================
  logic [15:0] lfsr;
  always_ff @(posedge aclk or negedge aresetn)
    if (!aresetn) lfsr <= 16'hBEEF;
    else          lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

  logic aw_go, w_go, ar_go, r_go;
  assign aw_go = !STALL_EN || lfsr[0] || lfsr[5];
  assign w_go  = !STALL_EN || lfsr[2] || lfsr[8];
  assign ar_go = !STALL_EN || lfsr[4] || lfsr[11];
  assign r_go  = !STALL_EN || lfsr[6] || lfsr[13];

  //===========================================================================
  // memory
  //===========================================================================
  logic [DATA_W-1:0] ram [RAM_WORDS];
  initial for (int i = 0; i < RAM_WORDS; i++) ram[i] = '0;

  function automatic logic [DATA_W-1:0] mem_read(logic [ADDR_W-1:0] a);
    logic [ADDR_W-1:0] w = {a[ADDR_W-1:2], 2'b00};
    if (a < RAM_END)      mem_read = ram[w[ADDR_W-1:2]];
    else if (a < ROM_END) mem_read = {rom_byte(w | 16'd3), rom_byte(w | 16'd2),
                                      rom_byte(w | 16'd1), rom_byte(w)};
    else                  mem_read = '0;
  endfunction

  //===========================================================================
  // WRITE PATH: AW FIFO (in order) -> W beats -> B slots (reordered by ID)
  //===========================================================================
  logic [ID_W-1:0]   awq_id    [MAX_OUT];
  logic [ADDR_W-1:0] awq_addr  [MAX_OUT];   // current beat address
  logic [7:0]        awq_len   [MAX_OUT];
  logic [2:0]        awq_size  [MAX_OUT];
  logic [1:0]        awq_burst [MAX_OUT];
  logic [ADDR_W-1:0] awq_wmask [MAX_OUT];
  logic [1:0]        awq_resp  [MAX_OUT];
  logic [SW-1:0]     awq_head, awq_tail;
  logic [SW:0]       awq_count;
  logic [7:0]        w_beat;

  // B response slots
  logic              bs_valid [MAX_OUT];
  logic [ID_W-1:0]   bs_id    [MAX_OUT];
  logic [1:0]        bs_resp  [MAX_OUT];
  logic [7:0]        bs_seq   [MAX_OUT];
  logic [2:0]        bs_wait  [MAX_OUT];   // random completion latency
  logic [7:0]        b_seq_ctr;
  logic [SW:0]       bs_count;
  logic [SW-1:0]     b_sel;

`ifdef BUG_TORN_READ
  // BUG: the upper half-word of every RAM write lands one clock late, so a
  // read in that clock sees new low bytes next to old high bytes
  localparam logic [STRB_W-1:0] WRITE_NOW = 4'b0011;
  logic              torn_pending;
  logic [ADDR_W-3:0] torn_word;
  logic [STRB_W-1:0] torn_strb;
  logic [DATA_W-1:0] torn_data;
  int unsigned       bug_triggered, bug_effective;
  final $display("BUG-ACTIVATION BUG_TORN_READ triggered=%0d effective=%0d", bug_triggered, bug_effective);
`else
  localparam logic [STRB_W-1:0] WRITE_NOW = '1;     // every byte lane is written at the W handshake
`endif

  logic aw_hs, w_hs, b_hs;
  assign awready = (awq_count < (SW+1)'(MAX_OUT)) && aw_go;
  assign wready  = (awq_count != 0) && (bs_count < (SW+1)'(MAX_OUT)) && w_go;
  assign aw_hs   = awvalid && awready;
  assign w_hs    = wvalid  && wready;
  assign b_hs    = bvalid  && bready;

  // the AW entry that owns the current W beat
  logic [SW-1:0] w_ent;
`ifdef BUG_W_ORDER
  assign w_ent = (awq_count > 1) ? awq_tail - 1'b1 : awq_head;   // BUG: newest AW gets the data
`else
  assign w_ent = awq_head;
`endif

  logic w_last_beat;
  assign w_last_beat  = (w_beat == awq_len[w_ent]);

  // free B slot
  logic [SW-1:0] bs_free;
  always_comb begin
    bs_free = '0;
    for (int i = MAX_OUT - 1; i >= 0; i--) if (!bs_valid[i]) bs_free = SW'(i);
  end

  logic b_push;
`ifdef BUG_B_EARLY
  assign b_push = w_hs && (w_beat == 8'd0);             // BUG: B before the last W beat
`else
  assign b_push = w_hs && w_last_beat;
`endif

  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      awq_head  <= '0;
      awq_tail  <= '0;
      awq_count <= '0;
      w_beat    <= '0;
      b_seq_ctr <= '0;
      for (int i = 0; i < MAX_OUT; i++) bs_valid[i] <= 1'b0;
`ifdef BUG_TORN_READ
      torn_pending <= 1'b0;
`endif
    end else begin
      // AW enqueue
      if (aw_hs) begin
        awq_id   [awq_tail] <= awid;
        awq_addr [awq_tail] <= awaddr;
        awq_len  [awq_tail] <= awlen;
        awq_size [awq_tail] <= awsize;
        awq_burst[awq_tail] <= awburst;
        awq_wmask[awq_tail] <= wrap_mask(awlen, awsize);
        awq_resp [awq_tail] <= region_resp(awaddr, 1'b1);
        awq_tail <= awq_tail + 1'b1;
      end
`ifdef BUG_TORN_READ
      torn_pending <= 1'b0;
      if (torn_pending)
        for (int i = 0; i < STRB_W; i++)
          if (torn_strb[i] && !WRITE_NOW[i]) ram[torn_word][8*i +: 8] <= torn_data[8*i +: 8];
`endif
      // W beat
      if (w_hs) begin
`ifdef BUG_W_DROP
        if (awq_resp[w_ent] == RESP_OKAY && !b_hs) begin    // BUG: a B handshake on the same clock drops the write
`else
        if (awq_resp[w_ent] == RESP_OKAY) begin
`endif
          for (int i = 0; i < STRB_W; i++)
            if (wstrb[i] && WRITE_NOW[i]) ram[awq_addr[w_ent][ADDR_W-1:2]][8*i +: 8] <= wdata[8*i +: 8];
`ifdef BUG_TORN_READ
          torn_pending <= 1'b1;
          torn_word    <= awq_addr[w_ent][ADDR_W-1:2];
          torn_strb    <= wstrb;
          torn_data    <= wdata;
`endif
        end
        awq_addr[w_ent] <= next_addr(awq_addr[w_ent], awq_size[w_ent], awq_burst[w_ent], awq_wmask[w_ent]);
        if (w_last_beat) begin
          w_beat   <= '0;
          awq_head <= awq_head + 1'b1;
        end else begin
          w_beat <= w_beat + 1'b1;
        end
      end
      awq_count <= awq_count + (SW+1)'(aw_hs) - (SW+1)'(w_hs && w_last_beat);

      // B slot allocate / free
      if (b_push) begin
        bs_valid[bs_free] <= 1'b1;
        bs_id   [bs_free] <= awq_id[w_ent];
        bs_resp [bs_free] <= awq_resp[w_ent];
        bs_seq  [bs_free] <= b_seq_ctr;
        bs_wait [bs_free] <= lfsr[14:12];
        b_seq_ctr         <= b_seq_ctr + 1'b1;
      end
      for (int i = 0; i < MAX_OUT; i++)
        if (bs_valid[i] && bs_wait[i] != 0) bs_wait[i] <= bs_wait[i] - 1'b1;
      if (b_hs) bs_valid[b_sel] <= 1'b0;
    end
  end

`ifdef BUG_W_DROP
  int unsigned bug_triggered, bug_effective;
  /* verilator lint_off BLKSEQ */  // simulation-only counters
  always @(posedge aclk) if (w_hs && b_hs && awq_resp[w_ent] == RESP_OKAY && wstrb != '0) begin
    bug_triggered++;
    for (int i = 0; i < STRB_W; i++)
      if (wstrb[i] && ram[awq_addr[w_ent][ADDR_W-1:2]][8*i +: 8] != wdata[8*i +: 8]) begin
        bug_effective++;                       // the dropped write would have changed memory
        break;
      end
  end
  /* verilator lint_on BLKSEQ */
  final $display("BUG-ACTIVATION BUG_W_DROP triggered=%0d effective=%0d", bug_triggered, bug_effective);
`endif

  always_comb begin
    bs_count = '0;
    for (int i = 0; i < MAX_OUT; i++) bs_count += (SW+1)'(bs_valid[i]);
  end

  // B scheduling: any slot that is the oldest outstanding response of its ID,
  // chosen pseudo-randomly -> responses reorder across IDs, never within one
  logic          b_elig [MAX_OUT];
  logic          b_found;
  logic [SW-1:0] b_pick, b_idx;
  always_comb begin
    for (int i = 0; i < MAX_OUT; i++) begin
      b_elig[i] = bs_valid[i] && (bs_wait[i] == 3'd0);
      for (int j = 0; j < MAX_OUT; j++)
        if (j != i && bs_valid[j] && bs_id[j] == bs_id[i] && $signed(bs_seq[j] - bs_seq[i]) < 0)
          b_elig[i] = 1'b0;
    end
    b_found = 1'b0;
    b_pick  = '0;
    b_idx   = '0;
    for (int k = MAX_OUT - 1; k >= 0; k--) begin
      b_idx = SW'(lfsr[SW+7:8] + SW'(k));
      if (b_elig[b_idx]) begin b_found = 1'b1; b_pick = b_idx; end
    end
  end

  // oldest B slot (used only by BUG_BID)
  logic [SW-1:0] b_oldest;
  always_comb begin
    b_oldest = '0;
    for (int i = MAX_OUT - 1; i >= 0; i--)
      if (bs_valid[i] && (!bs_valid[b_oldest] || $signed(bs_seq[i] - bs_seq[b_oldest]) < 0))
        b_oldest = SW'(i);
  end

  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      bvalid <= 1'b0;
      bid    <= '0;
      bresp  <= RESP_OKAY;
      b_sel  <= '0;
    end else if (!bvalid || b_hs) begin
      bvalid <= 1'b0;
      if (b_found && !(b_hs && b_pick == b_sel)) begin
        bvalid <= 1'b1;
`ifdef BUG_BID
        bid    <= bs_id[b_oldest];                            // BUG: wrong BID when reordered
`else
        bid    <= bs_id[b_pick];
`endif
        bresp  <= bs_resp[b_pick];
        b_sel  <= b_pick;
      end
    end
  end

  //===========================================================================
  // READ PATH: AR slots -> scheduler (reorder + interleave across IDs)
  //===========================================================================
  logic              rs_valid [MAX_OUT];
  logic [ID_W-1:0]   rs_id    [MAX_OUT];
  logic [ADDR_W-1:0] rs_addr  [MAX_OUT];
  logic [7:0]        rs_left  [MAX_OUT];   // beats remaining after this one
  logic [2:0]        rs_size  [MAX_OUT];
  logic [1:0]        rs_burst [MAX_OUT];
  logic [ADDR_W-1:0] rs_wmask [MAX_OUT];
  logic [7:0]        rs_seq   [MAX_OUT];
  logic [2:0]        rs_wait  [MAX_OUT];
  logic [7:0]        r_seq_ctr;
  logic              r_cur_valid;
  logic [SW-1:0]     r_cur;

  logic ar_hs, r_hs, r_free_found;
  logic [SW-1:0] rs_free;
  always_comb begin
    r_free_found = 1'b0;
    rs_free      = '0;
    for (int i = MAX_OUT - 1; i >= 0; i--)
      if (!rs_valid[i]) begin r_free_found = 1'b1; rs_free = SW'(i); end
  end

  assign arready = r_free_found && ar_go;
  assign ar_hs   = arvalid && arready;
  assign r_hs    = rvalid && rready;

  logic          r_elig [MAX_OUT];
  logic          r_found;
  logic [SW-1:0] r_pick, r_idx;
  always_comb begin
    for (int i = 0; i < MAX_OUT; i++) begin
      r_elig[i] = rs_valid[i] && (rs_wait[i] == 3'd0);
`ifndef BUG_SAME_ID_ORDER
      for (int j = 0; j < MAX_OUT; j++)
        if (j != i && rs_valid[j] && rs_id[j] == rs_id[i] && $signed(rs_seq[j] - rs_seq[i]) < 0)
          r_elig[i] = 1'b0;                              // an older read of this ID exists
`endif
    end
    r_found = 1'b0;
    r_pick  = '0;
    r_idx   = '0;
    // stay on the current burst unless interleaving and the LFSR says switch
    if (r_cur_valid && r_elig[r_cur] && (!INTERLEAVE_EN || lfsr[3])) begin
      r_found = 1'b1;
      r_pick  = r_cur;
    end else begin
      for (int k = MAX_OUT - 1; k >= 0; k--) begin
        r_idx = SW'(lfsr[SW+11:12] + SW'(k));
        if (r_elig[r_idx] && (INTERLEAVE_EN || !r_cur_valid || r_idx == r_cur)) begin
          r_found = 1'b1;
          r_pick  = r_idx;
        end
      end
    end
  end

  logic r_launch;                       // this clock reads memory into the R register
  assign r_launch = (!rvalid || r_hs) && r_found && r_go;

`ifdef BUG_RDATA_REFRESH
  // BUG: while a beat waits for RREADY the data register keeps reloading from
  // RAM, so RDATA changes under RVALID
  logic [ADDR_W-1:0] r_data_addr;
  int unsigned       bug_triggered, bug_effective;
  /* verilator lint_off BLKSEQ */  // simulation-only counters
  always @(posedge aclk) if (rvalid && !rready) begin
    bug_triggered++;
    if (mem_read(r_data_addr) != rdata) bug_effective++;
  end
  /* verilator lint_on BLKSEQ */
  final $display("BUG-ACTIVATION BUG_RDATA_REFRESH triggered=%0d effective=%0d", bug_triggered, bug_effective);
`endif
`ifdef BUG_STALE_READ
  // BUG: a one-word read buffer is reused when the next launch hits the same
  // word, but RAM writes never invalidate it, so a read can return stale data
  logic              rbuf_valid;
  logic [ADDR_W-3:0] rbuf_word;
  logic [DATA_W-1:0] rbuf_data;
  logic              rbuf_hit;
  assign rbuf_hit = rbuf_valid && (rbuf_word == rs_addr[r_pick][ADDR_W-1:2]);
  int unsigned       bug_triggered, bug_effective;
  /* verilator lint_off BLKSEQ */  // simulation-only counters
  always @(posedge aclk) if (r_launch && rbuf_hit) begin
    bug_triggered++;
    if (rbuf_data != mem_read(rs_addr[r_pick])) bug_effective++;
  end
  /* verilator lint_on BLKSEQ */
  final $display("BUG-ACTIVATION BUG_STALE_READ triggered=%0d effective=%0d", bug_triggered, bug_effective);
`endif
`ifdef BUG_R_DUP
  int unsigned bug_triggered;
  /* verilator lint_off BLKSEQ */  // simulation-only counters
  always @(posedge aclk) if (r_hs && !r_launch && lfsr[9] && lfsr[1]) bug_triggered++;
  /* verilator lint_on BLKSEQ */
  final $display("BUG-ACTIVATION BUG_R_DUP triggered=%0d effective=%0d", bug_triggered, bug_triggered);
`endif
`ifdef BUG_TORN_READ
  /* verilator lint_off BLKSEQ */  // simulation-only counters
  always @(posedge aclk)
    if (r_launch && torn_pending && rs_addr[r_pick][ADDR_W-1:2] == torn_word) begin
      bug_triggered++;
      for (int i = 0; i < STRB_W; i++)
        if (torn_strb[i] && !WRITE_NOW[i] && ram[torn_word][8*i +: 8] != torn_data[8*i +: 8]) begin
          bug_effective++;                     // the read loads a half-updated word
          break;
        end
    end
  /* verilator lint_on BLKSEQ */
`endif

  always_ff @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
      for (int i = 0; i < MAX_OUT; i++) rs_valid[i] <= 1'b0;
      r_seq_ctr   <= '0;
      r_cur_valid <= 1'b0;
      r_cur       <= '0;
      rvalid      <= 1'b0;
      rid         <= '0;
      rdata       <= '0;
      rresp       <= RESP_OKAY;
      rlast       <= 1'b0;
`ifdef BUG_STALE_READ
      rbuf_valid  <= 1'b0;
`endif
    end else begin
      for (int i = 0; i < MAX_OUT; i++)
        if (rs_valid[i] && rs_wait[i] != 0) rs_wait[i] <= rs_wait[i] - 1'b1;

      if (ar_hs) begin
        rs_valid[rs_free] <= 1'b1;
        rs_id   [rs_free] <= arid;
        rs_addr [rs_free] <= araddr;
        rs_left [rs_free] <= arlen;
        rs_size [rs_free] <= arsize;
        rs_burst[rs_free] <= arburst;
        rs_wmask[rs_free] <= wrap_mask(arlen, arsize);
        rs_seq  [rs_free] <= r_seq_ctr;
        rs_wait [rs_free] <= lfsr[2:0];
        r_seq_ctr         <= r_seq_ctr + 1'b1;
      end

`ifdef BUG_R_DUP
      if (r_hs && !r_launch && !(lfsr[9] && lfsr[1])) rvalid <= 1'b0;  // BUG: sometimes the beat is sent twice
`else
      if (r_hs && !r_launch) rvalid <= 1'b0;
`endif
`ifdef BUG_RDATA_REFRESH
      if (rvalid && !rready) rdata <= mem_read(r_data_addr);
`endif
      if (r_launch) begin
        rvalid <= 1'b1;
        rid    <= rs_id[r_pick];
        rdata  <= mem_read(rs_addr[r_pick]);
`ifdef BUG_RDATA_REFRESH
        r_data_addr <= rs_addr[r_pick];
`endif
`ifdef BUG_STALE_READ
        if (rbuf_hit) rdata <= rbuf_data;
        else begin
          rbuf_valid <= (rs_addr[r_pick] < RAM_END);
          rbuf_word  <= rs_addr[r_pick][ADDR_W-1:2];
          rbuf_data  <= mem_read(rs_addr[r_pick]);
        end
`endif
        rresp  <= region_resp(rs_addr[r_pick], 1'b0);
`ifdef BUG_RLAST_EARLY
        rlast  <= (rs_left[r_pick] <= 8'd1);                  // BUG: RLAST one beat early
`else
        rlast  <= (rs_left[r_pick] == 8'd0);
`endif
        rs_addr[r_pick] <= next_addr(rs_addr[r_pick], rs_size[r_pick], rs_burst[r_pick], rs_wmask[r_pick]);
        rs_left[r_pick] <= rs_left[r_pick] - 1'b1;
        if (rs_left[r_pick] == 8'd0) begin
          rs_valid[r_pick] <= 1'b0;
          r_cur_valid      <= 1'b0;
        end else begin
          r_cur_valid <= 1'b1;
          r_cur       <= r_pick;
        end
      end
    end
  end

  // accepted but unused: WLAST is redundant with AWLEN; lock/cache/prot/qos
  /* verilator coverage_off */
  logic unused_ok;
  /* verilator coverage_on */
  assign unused_ok = &{1'b0, wlast, awlock, awcache, awprot, awqos, arlock, arcache, arprot, arqos};

endmodule : axi4_mem_slave
