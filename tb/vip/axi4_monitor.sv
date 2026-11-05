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
//=============================================================================
class axi4_monitor extends uvm_monitor;
  `uvm_component_utils(axi4_monitor)

  virtual axi4_if                 vif;
  uvm_analysis_port #(axi4_txn)   ap;
  uvm_analysis_port #(axi4_wbeat) wbeat_ap;

  local axi4_txn  aw_order[$];        // writes still receiving W data, AW order
  local axi4_txn  wr_by_id[16][$];    // writes awaiting B, per ID
  local axi4_txn  rd_by_id[16][$];    // reads awaiting R, per ID
  local axi4_txn  all_wr[$], all_rd[$]; // issue order, for reorder detection
  local bit [31:0] early_wdata[$];
  local bit [3:0]  early_wstrb[$];
  local realtime   early_wt[$];
  local axi4_txn  last_r_txn;

  int unsigned n_wr, n_rd, n_wr_reordered, n_rd_reordered, n_rd_interleaved;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap       = new("ap", this);
    wbeat_ap = new("wbeat_ap", this);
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
    return t;
  endfunction

  local function void sample();
    axi4_txn t;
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

  function void check_phase(uvm_phase phase);
    if (all_wr.size() || all_rd.size())
      `uvm_error("AXI4_MON", $sformatf("test ended with %0d writes / %0d reads outstanding",
                 all_wr.size(), all_rd.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("AXI4_MON", $sformatf("observed %0d writes (%0d reordered), %0d reads (%0d reordered, %0d interleaved)",
              n_wr, n_wr_reordered, n_rd, n_rd_reordered, n_rd_interleaved), UVM_LOW)
  endfunction

endclass : axi4_monitor
