//=============================================================================
// axi4_master_driver.sv
//
// Pipelined AXI4 master. The dispatcher takes items from the sequencer and
// calls item_done() immediately, so a sequence can have up to
// max_outstanding bursts in flight. Five independent channel threads:
//
//   AW, AR : address phase in dispatch order, random address delays
//   W      : data in AW order (AXI4 has no write interleaving), random beat
//            gaps; may legally run ahead of its AW
//   B, R   : random READY back-pressure; responses matched to the OLDEST
//            outstanding burst of the returned ID (AXI4 same-ID ordering),
//            so reordering across IDs and R-beat interleaving just work
//
// Every thread only drives on clocking-block events (a drive between events
// is deferred and can be lost - see the fp32-axi4lite-uvm bug log).
//
// Reset: when ARESETn falls the channel threads are killed, the bus is
// idled, every queued or in-flight burst is completed as 'aborted' (so the
// sequences waiting on it move on), the per-ID queues and the outstanding
// count are cleared, and the threads restart after ARESETn rises. Bursts the
// sequencer hands over during reset wait until it ends.
//=============================================================================
class axi4_master_driver extends uvm_driver #(axi4_txn);
  `uvm_component_utils(axi4_master_driver)

  virtual axi4_if vif;
  int unsigned max_outstanding = 8;
  int unsigned bready_pct      = 70;     // % of cycles BREADY is high
  int unsigned rready_pct      = 70;
  int unsigned stall_pct       = 3;      // % chance per cycle to start a 4-24 cycle stall
  int unsigned timeout_cycles  = 5000;

  local axi4_txn aw_q[$], w_q[$], ar_q[$];
  local axi4_txn wr_wait[16][$];        // per ID, AW order
  local axi4_txn rd_wait[16][$];        // per ID, AR order
  local int unsigned outstanding;
  local int unsigned idle_cycles;
  local bit          in_reset;
  int unsigned       n_aborted;            // bursts dropped by resets

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual axi4_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "axi4_if not found in config_db")
    void'(uvm_config_db#(int unsigned)::get(this, "", "max_outstanding", max_outstanding));
    void'(uvm_config_db#(int unsigned)::get(this, "", "bready_pct", bready_pct));
    void'(uvm_config_db#(int unsigned)::get(this, "", "rready_pct", rready_pct));
    void'(uvm_config_db#(int unsigned)::get(this, "", "stall_pct", stall_pct));
  endfunction

  task run_phase(uvm_phase phase);
    vif.drive_idle();
    @(posedge vif.aresetn);
    @(vif.drv_cb);
    fork
      dispatch();
    join_none
    forever begin
      // channel threads run until ARESETn falls
      fork begin
        fork
          aw_thread();
          w_thread();
          ar_thread();
          b_thread();
          r_thread();
          watchdog();
          @(negedge vif.aresetn);
        join_any
        disable fork;
      end join
      handle_reset();
    end
  endtask

  // The slave forgets everything in flight on reset; so does the master.
  local task handle_reset();
    int unsigned n = 0;
    in_reset = 1;
    vif.drive_idle();
    foreach (wr_wait[i]) foreach (wr_wait[i][k]) begin abort(wr_wait[i][k]); n++; end
    foreach (rd_wait[i]) foreach (rd_wait[i][k]) begin abort(rd_wait[i][k]); n++; end
    foreach (wr_wait[i]) wr_wait[i].delete();
    foreach (rd_wait[i]) rd_wait[i].delete();
    aw_q.delete(); w_q.delete(); ar_q.delete();
    outstanding = 0;
    idle_cycles = 0;
    n_aborted += n;
    `uvm_info("AXI4_DRV", $sformatf("reset: %0d bursts aborted", n), UVM_LOW)
    // a clocking-block drive issued on the last edge lands one output skew
    // (#1 = 1 ns) later and could raise a VALID again: idle the bus after it
    #2ns;
    vif.drive_idle();
    @(posedge vif.aresetn);
    @(vif.drv_cb);
    in_reset = 0;
  endtask

  local function void abort(axi4_txn t);
    t.aborted = 1;
    t.done    = 1;
  endfunction

  // READY policy: random per cycle, plus occasional multi-cycle stalls so
  // responses pile up in the slave (smooth random READY alone left the B
  // queue almost always at depth 1, so write-response reordering was rare)
  local function bit ready_policy(int unsigned pct, ref int unsigned stall);
    if (stall != 0) begin stall--; return 1'b0; end
    if ($urandom_range(99) < stall_pct) begin stall = $urandom_range(24, 4); return 1'b0; end
    return ($urandom_range(99) < pct);
  endfunction

  function int unsigned num_outstanding();
    return outstanding;
  endfunction

  //--------------------------------------------------------------------------
  task automatic dispatch();
    forever begin
      seq_item_port.get_next_item(req);
      while (in_reset || outstanding >= max_outstanding) @(vif.drv_cb);
      outstanding++;
      req.done    = 0;
      req.aborted = 0;
      if (req.dir == AXI4_WRITE) begin
        aw_q.push_back(req);
        w_q.push_back(req);
        wr_wait[req.id].push_back(req);
      end else begin
        ar_q.push_back(req);
        rd_wait[req.id].push_back(req);
      end
      seq_item_port.item_done();
    end
  endtask

  local function void complete(axi4_txn t);
    t.done = 1;
    outstanding--;
    `uvm_info("AXI4_DRV", {"done ", t.convert2string()}, UVM_HIGH)
  endfunction

  //--------------------------------------------------------------------------
  task automatic aw_thread();
    forever begin
      axi4_txn t;
      if (aw_q.size() == 0) begin @(vif.drv_cb); continue; end
      t = aw_q.pop_front();
      repeat (t.addr_delay) @(vif.drv_cb);
      vif.drv_cb.awvalid <= 1'b1;
      vif.drv_cb.awid    <= t.id;
      vif.drv_cb.awaddr  <= t.addr;
      vif.drv_cb.awlen   <= t.len;
      vif.drv_cb.awsize  <= t.size;
      vif.drv_cb.awburst <= t.burst;
      vif.drv_cb.awlock  <= 1'b0;
      vif.drv_cb.awcache <= t.cache;
      vif.drv_cb.awprot  <= t.prot;
      vif.drv_cb.awqos   <= t.qos;
      do @(vif.drv_cb); while (!vif.drv_cb.awready);
      vif.drv_cb.awvalid <= 1'b0;
    end
  endtask

  task automatic ar_thread();
    forever begin
      axi4_txn t;
      if (ar_q.size() == 0) begin @(vif.drv_cb); continue; end
      t = ar_q.pop_front();
      repeat (t.addr_delay) @(vif.drv_cb);
      vif.drv_cb.arvalid <= 1'b1;
      vif.drv_cb.arid    <= t.id;
      vif.drv_cb.araddr  <= t.addr;
      vif.drv_cb.arlen   <= t.len;
      vif.drv_cb.arsize  <= t.size;
      vif.drv_cb.arburst <= t.burst;
      vif.drv_cb.arlock  <= 1'b0;
      vif.drv_cb.arcache <= t.cache;
      vif.drv_cb.arprot  <= t.prot;
      vif.drv_cb.arqos   <= t.qos;
      do @(vif.drv_cb); while (!vif.drv_cb.arready);
      vif.drv_cb.arvalid <= 1'b0;
    end
  endtask

  task automatic w_thread();
    forever begin
      axi4_txn t;
      if (w_q.size() == 0) begin @(vif.drv_cb); continue; end
      t = w_q.pop_front();
      for (int unsigned n = 0; n < t.beats(); n++) begin
        if (t.beat_gap[n] != 0) begin
          vif.drv_cb.wvalid <= 1'b0;
          repeat (t.beat_gap[n]) @(vif.drv_cb);
        end
        vif.drv_cb.wvalid <= 1'b1;
        vif.drv_cb.wdata  <= t.data[n];
        vif.drv_cb.wstrb  <= t.strb[n];
        vif.drv_cb.wlast  <= (n == t.beats() - 1);
        do @(vif.drv_cb); while (!vif.drv_cb.wready);
      end
      vif.drv_cb.wvalid <= 1'b0;
      vif.drv_cb.wlast  <= 1'b0;
    end
  endtask

  //--------------------------------------------------------------------------
  task automatic b_thread();
    bit ready_q = 0;
    int unsigned stall = 0;
    forever begin
      @(vif.drv_cb);
      if (vif.drv_cb.bvalid && ready_q) begin
        int unsigned i = vif.drv_cb.bid;
        if (wr_wait[i].size() == 0) begin
          `uvm_error("AXI4_DRV", $sformatf("BRESP for ID %0h with no outstanding write", i))
        end else begin
          axi4_txn t = wr_wait[i].pop_front();
          t.resp.delete();
          t.resp.push_back(vif.drv_cb.bresp);
          complete(t);
        end
      end
      ready_q = ready_policy(bready_pct, stall);
      vif.drv_cb.bready <= ready_q;
    end
  endtask

  task automatic r_thread();
    bit ready_q = 0;
    int unsigned stall = 0;
    forever begin
      @(vif.drv_cb);
      if (vif.drv_cb.rvalid && ready_q) begin
        int unsigned i = vif.drv_cb.rid;
        if (rd_wait[i].size() == 0) begin
          `uvm_error("AXI4_DRV", $sformatf("R beat for ID %0h with no outstanding read", i))
        end else begin
          axi4_txn t = rd_wait[i][0];
          t.data.push_back(vif.drv_cb.rdata);
          t.resp.push_back(vif.drv_cb.rresp);
          if (vif.drv_cb.rlast) begin
            if (t.data.size() != t.beats())
              `uvm_error("AXI4_DRV", $sformatf("RLAST after %0d beats, expected %0d: %s",
                         t.data.size(), t.beats(), t.convert2string()))
            void'(rd_wait[i].pop_front());
            complete(t);
          end else if (t.data.size() >= t.beats()) begin
            `uvm_error("AXI4_DRV", $sformatf("missing RLAST on beat %0d: %s", t.data.size(), t.convert2string()))
          end
        end
      end
      ready_q = ready_policy(rready_pct, stall);
      vif.drv_cb.rready <= ready_q;
    end
  endtask

  // a transaction that never completes becomes a FATAL, not a hang
  task automatic watchdog();
    int unsigned last = 0;
    forever begin
      @(vif.drv_cb);
      if (outstanding == 0 || outstanding != last) idle_cycles = 0;
      else if (++idle_cycles > timeout_cycles)
        `uvm_fatal("AXI4_TIMEOUT", $sformatf("%0d transactions made no progress for %0d cycles",
                   outstanding, timeout_cycles))
      last = outstanding;
    end
  endtask

endclass : axi4_master_driver
