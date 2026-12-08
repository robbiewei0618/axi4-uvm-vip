//=============================================================================
// axi4_monitor.sv
//
// Passive AXI4 monitor.
//   * ap       : complete bursts (writes at B, reads at RLAST) with per-beat
//                timestamps, outstanding depth at issue, reorder/interleave flags
//   * wbeat_ap : every write beat at the moment it is accepted, with its byte
//                address - the memory model needs write *times*, which a
//                burst-level item published at B would be too late to give
// W beats are associated with AWs in order and may precede their AW.
//
// Read beats also record when RVALID first showed that beat. A beat that
// waits for RREADY keeps RVALID high without a handshake; back-to-back beats
// hand over on consecutive clocks. So a new beat starts when RVALID is seen
// after an idle clock or right after a handshake - that is what separates
// "one beat waiting" from "a new beat every clock".
//
// Reset: the slave drops every burst in flight, so the monitor drops its
// per-ID queues too (write beats already accepted stay published: the slave
// wrote them), restarts its R-beat count and tells subscribers via reset_ap
// (the number of bursts dropped).
//=============================================================================
class axi4_monitor extends uvm_monitor;
  `uvm_component_utils(axi4_monitor)

  virtual axi4_if                 vif;
  uvm_analysis_port #(axi4_txn)   ap;
  uvm_analysis_port #(axi4_wbeat) wbeat_ap;
  uvm_analysis_port #(int unsigned) reset_ap;

  local axi4_txn  aw_order[$];        // writes still receiving W data, AW order
  local axi4_txn  wr_by_id[16][$];    // writes awaiting B, per ID
  local axi4_txn  rd_by_id[16][$];    // reads awaiting R, per ID
  local axi4_txn  all_wr[$], all_rd[$]; // issue order, for reorder detection
  local bit [31:0] early_wdata[$];
  local bit [3:0]  early_wstrb[$];
  local realtime   early_wt[$];
  local axi4_txn  last_r_txn;

  // R channel state at the previous clock, for first-RVALID tracking
  local bit          r_valid_prev, r_hs_prev;
  local realtime     r_visible_since;     // when the beat now on the bus first showed RVALID
  local int unsigned r_beats_seen;        // global R-beat counter (pairs with DUT probes)
  local bit          in_reset = 1;     // power-on reset is not reported

  int unsigned n_wr, n_rd, n_wr_reordered, n_rd_reordered, n_rd_interleaved;
  int unsigned n_dropped;           // bursts dropped by resets

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap       = new("ap", this);
    wbeat_ap = new("wbeat_ap", this);
    reset_ap = new("reset_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual axi4_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "axi4_if not found in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    @(posedge vif.aresetn);
    forever begin
      @(vif.mon_cb);
      sample();
    end
  endtask

  local function void push_wbeat(axi4_txn t, bit [31:0] d, bit [3:0] s, realtime when);
    axi4_wbeat b = axi4_wbeat::type_id::create("wbeat");
    b.addr = t.beat_addr(t.data.size());
    b.data = d;
    b.strb = s;
    b.ram  = (axi4_region(t.addr) == REG_RAM);
    b.t    = when;
    t.data.push_back(d);
    t.strb.push_back(s);
    t.t_beat.push_back(when);
    wbeat_ap.write(b);
    if (t.data.size() == t.beats()) void'(aw_order.pop_front());
  endfunction

  local function axi4_txn new_txn(axi4_dir_e dir);
    axi4_txn t = axi4_txn::type_id::create(dir == AXI4_WRITE ? "mon_wr" : "mon_rd");
    t.dir    = dir;
    t.t_addr = $realtime;
    t.data.delete(); t.strb.delete(); t.resp.delete(); t.t_beat.delete();
    t.t_first_valid.delete(); t.r_beat_index.delete();
    return t;
  endfunction

  local function void sample();
    axi4_txn t;
    if (!vif.mon_cb.aresetn) begin
      handle_reset();
      return;
    end
    in_reset = 0;
    // ---------------- AW ----------------
    if (vif.mon_cb.awvalid && vif.mon_cb.awready) begin
      t = new_txn(AXI4_WRITE);
      t.id = vif.mon_cb.awid;   t.addr = vif.mon_cb.awaddr; t.len = vif.mon_cb.awlen;
      t.size = vif.mon_cb.awsize; t.burst = vif.mon_cb.awburst;
      t.cache = vif.mon_cb.awcache; t.prot = vif.mon_cb.awprot; t.qos = vif.mon_cb.awqos;
      t.outstanding_at_issue = all_wr.size() + 1;
      aw_order.push_back(t);
      wr_by_id[t.id].push_back(t);
      all_wr.push_back(t);
      // W beats that arrived before this AW
      while (early_wdata.size() > 0 && aw_order.size() > 0 && aw_order[0] == t)
        push_wbeat(t, early_wdata.pop_front(), early_wstrb.pop_front(), early_wt.pop_front());
    end
    // ---------------- W -----------------
    if (vif.mon_cb.wvalid && vif.mon_cb.wready) begin
      if (aw_order.size() > 0 && early_wdata.size() == 0) begin
        t = aw_order[0];
        if (vif.mon_cb.wlast != (t.data.size() == t.beats() - 1))
          `uvm_error("AXI4_MON", $sformatf("WLAST=%0b on beat %0d of %s", vif.mon_cb.wlast,
                     t.data.size(), t.convert2string()))
        push_wbeat(t, vif.mon_cb.wdata, vif.mon_cb.wstrb, $realtime);
      end else begin
        early_wdata.push_back(vif.mon_cb.wdata);
        early_wstrb.push_back(vif.mon_cb.wstrb);
        early_wt.push_back($realtime);
      end
    end
    // ---------------- B -----------------
    if (vif.mon_cb.bvalid && vif.mon_cb.bready) begin
      int unsigned i = vif.mon_cb.bid;
      if (wr_by_id[i].size() == 0 || wr_by_id[i][0].data.size() != wr_by_id[i][0].beats()) begin
        `uvm_error("AXI4_MON", $sformatf("B for ID %0h with no completed write burst", i))
      end else begin
        t = wr_by_id[i].pop_front();
        t.resp.push_back(vif.mon_cb.bresp);
        t.t_resp = $realtime;
        foreach (all_wr[k]) if (all_wr[k] == t) begin
          t.reordered = (k != 0);           // an older write is still waiting for B
          all_wr.delete(k);
          break;
        end
        n_wr++; n_wr_reordered += t.reordered;
        `uvm_info("AXI4_MON", t.convert2string(), UVM_HIGH)
        ap.write(t);
      end
    end
    // ---------------- AR ----------------
    if (vif.mon_cb.arvalid && vif.mon_cb.arready) begin
      t = new_txn(AXI4_READ);
      t.id = vif.mon_cb.arid;   t.addr = vif.mon_cb.araddr; t.len = vif.mon_cb.arlen;
      t.size = vif.mon_cb.arsize; t.burst = vif.mon_cb.arburst;
      t.cache = vif.mon_cb.arcache; t.prot = vif.mon_cb.arprot; t.qos = vif.mon_cb.arqos;
      t.outstanding_at_issue = all_rd.size() + 1;
      rd_by_id[t.id].push_back(t);
      all_rd.push_back(t);
    end
    // ---------------- R -----------------
    if (vif.mon_cb.rvalid && (!r_valid_prev || r_hs_prev))
      r_visible_since = $realtime;        // a new beat appeared on the bus
    r_valid_prev = vif.mon_cb.rvalid;
    r_hs_prev    = vif.mon_cb.rvalid && vif.mon_cb.rready;
    if (vif.mon_cb.rvalid && vif.mon_cb.rready) begin
      int unsigned i = vif.mon_cb.rid;
      if (rd_by_id[i].size() == 0) begin
        `uvm_error("AXI4_MON", $sformatf("R beat for ID %0h with no outstanding read", i))
      end else begin
        t = rd_by_id[i][0];
        if (last_r_txn != null && last_r_txn != t && last_r_txn.data.size() != 0 &&
            last_r_txn.data.size() < last_r_txn.beats()) begin
          t.interleaved = 1;
          last_r_txn.interleaved = 1;
        end
        last_r_txn = t;
        t.data.push_back(vif.mon_cb.rdata);
        t.resp.push_back(vif.mon_cb.rresp);
        t.t_beat.push_back($realtime);
        t.t_first_valid.push_back(r_visible_since);
        t.r_beat_index.push_back(r_beats_seen);
        r_beats_seen++;
        if (vif.mon_cb.rlast != (t.data.size() == t.beats()))
          `uvm_error("AXI4_MON", $sformatf("RLAST=%0b on beat %0d of %s", vif.mon_cb.rlast,
                     t.data.size() - 1, t.convert2string()))
        if (vif.mon_cb.rlast || t.data.size() == t.beats()) begin
          void'(rd_by_id[i].pop_front());
          t.t_resp = $realtime;
          foreach (all_rd[k]) if (all_rd[k] == t) begin
            t.reordered = (k != 0);         // an older read is still outstanding
            all_rd.delete(k);
            break;
          end
          n_rd++; n_rd_reordered += t.reordered; n_rd_interleaved += t.interleaved;
          `uvm_info("AXI4_MON", t.convert2string(), UVM_HIGH)
          ap.write(t);
        end
      end
    end
  endfunction

  // The slave drops everything in flight on reset, so any burst still open
  // here can never complete: report it and start clean.
  local function void handle_reset();
    int unsigned dropped;
    r_valid_prev = 0;
    r_hs_prev    = 0;
    if (in_reset) return;
    in_reset     = 1;
    r_beats_seen = 0;
    dropped      = all_wr.size() + all_rd.size();
    n_dropped   += dropped;
    `uvm_info("AXI4_MON", $sformatf("reset: dropped %0d writes / %0d reads in flight", all_wr.size(),
              all_rd.size()), UVM_LOW)
    aw_order.delete(); all_wr.delete(); all_rd.delete();
    early_wdata.delete(); early_wstrb.delete(); early_wt.delete();
    foreach (wr_by_id[i]) wr_by_id[i].delete();
    foreach (rd_by_id[i]) rd_by_id[i].delete();
    last_r_txn = null;
    reset_ap.write(dropped);
  endfunction

  function void check_phase(uvm_phase phase);
    if (all_wr.size() || all_rd.size())
      `uvm_error("AXI4_MON", $sformatf("test ended with %0d writes / %0d reads outstanding",
                 all_wr.size(), all_rd.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("AXI4_MON", $sformatf("observed %0d writes (%0d reordered), %0d reads (%0d reordered, %0d interleaved), %0d dropped by reset",
              n_wr, n_wr_reordered, n_rd, n_rd_reordered, n_rd_interleaved, n_dropped), UVM_LOW)
  endfunction

endclass : axi4_monitor
