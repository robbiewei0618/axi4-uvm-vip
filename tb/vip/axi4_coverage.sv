//=============================================================================
// axi4_coverage.sv  -  burst-level AXI4 functional coverage
//=============================================================================
class axi4_coverage extends uvm_subscriber #(axi4_txn);
  `uvm_component_utils(axi4_coverage)

  axi4_txn      tr;
  axi4_region_e region;
  int unsigned  nbeats;
  bit           unaligned, wraps, edge_4k, partial_strb;

  covergroup cg;
    option.per_instance = 1;

    cp_dir:   coverpoint tr.dir;
    cp_burst: coverpoint tr.burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
    cp_size:  coverpoint tr.size  { bins b1 = {0}; bins b2 = {1}; bins b4 = {2}; }
    cp_len:   coverpoint nbeats {
      bins one = {1}; bins two = {2}; bins four = {[3:4]}; bins eight = {[5:8]};
      bins sixteen = {[9:16]}; bins long_ = {[17:255]}; bins max = {256};
    }
    cp_region: coverpoint region;
    cp_resp:  coverpoint tr.resp[0] { bins okay = {0}; bins slverr = {2}; bins decerr = {3};
                                      illegal_bins exokay = {1}; }
    cp_id:    coverpoint tr.id;
    cp_outstanding: coverpoint tr.outstanding_at_issue {
      bins one = {1}; bins two = {2}; bins three = {3}; bins four = {4}; bins more = {[5:$]};
    }
    cp_unaligned: coverpoint unaligned    { bins yes = {1}; }
    cp_wraps:     coverpoint wraps        { bins yes = {1}; }
    cp_edge_4k:   coverpoint edge_4k      { bins yes = {1}; }
    cp_partial:   coverpoint partial_strb { bins yes = {1}; }
    cp_reordered: coverpoint tr.reordered { bins yes = {1}; }

    x_dir_burst_size: cross cp_dir, cp_burst, cp_size;
    x_burst_len: cross cp_burst, cp_len {
      ignore_bins wrap_illegal  = binsof(cp_burst.wrap)  && binsof(cp_len) intersect {1, [17:256]};
      ignore_bins fixed_illegal = binsof(cp_burst.fixed) && binsof(cp_len) intersect {[17:256]};
    }
    x_dir_region: cross cp_dir, cp_region;
    x_dir_reordered: cross cp_dir, cp_reordered;
    // the slave holds at most 4 reads; >4 writes are possible (4 AW + 4 owed B)
    x_dir_outstanding: cross cp_dir, cp_outstanding {
      ignore_bins rd_more = binsof(cp_dir) intersect {AXI4_READ} && binsof(cp_outstanding.more);
    }
  endgroup

  covergroup cg_rd;
    option.per_instance = 1;
    cp_burst_r: coverpoint tr.burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
    cp_interleaved: coverpoint tr.interleaved { bins yes = {1}; }
    x_burst_interleaved: cross cp_burst_r, cp_interleaved;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg    = new();
    cg_rd = new();
  endfunction

  function void write(axi4_txn t);
    int unsigned nb = 1 << t.size;
    tr        = t;
    nbeats    = t.beats();
    region    = axi4_region(t.addr);
    unaligned = (t.burst == 2'b01) && (t.addr % nb != 0);
    wraps     = (t.burst == 2'b10) && (t.addr % (nb * nbeats) != 0);
    edge_4k   = (t.burst == 2'b01) &&
                (((t.addr - t.addr % nb) % 4096) + nbeats * nb == 4096);
    partial_strb = 0;
    if (t.dir == AXI4_WRITE)
      foreach (t.strb[n]) if (t.strb[n] != axi4_lanes(t.beat_addr(n), t.size)) partial_strb = 1;
    cg.sample();
    if (t.dir == AXI4_READ) cg_rd.sample();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("AXI4 burst coverage: %0.2f%%", cg.get_inst_coverage()), UVM_LOW)
    `uvm_info("COV", $sformatf("AXI4 read-interleave coverage: %0.2f%%", cg_rd.get_inst_coverage()), UVM_LOW)
    `uvm_info("COV_DETAIL", $sformatf({"dir=%0.0f burst=%0.0f size=%0.0f len=%0.0f region=%0.0f resp=%0.0f id=%0.0f ",
              "outstanding=%0.0f unaligned=%0.0f wraps=%0.0f edge4k=%0.0f partial=%0.0f reordered=%0.0f | ",
              "x_dir_burst_size=%0.1f x_burst_len=%0.1f x_dir_region=%0.1f x_dir_reordered=%0.1f x_dir_outstanding=%0.1f"},
              cg.cp_dir.get_inst_coverage(), cg.cp_burst.get_inst_coverage(), cg.cp_size.get_inst_coverage(),
              cg.cp_len.get_inst_coverage(), cg.cp_region.get_inst_coverage(), cg.cp_resp.get_inst_coverage(),
              cg.cp_id.get_inst_coverage(), cg.cp_outstanding.get_inst_coverage(), cg.cp_unaligned.get_inst_coverage(),
              cg.cp_wraps.get_inst_coverage(), cg.cp_edge_4k.get_inst_coverage(), cg.cp_partial.get_inst_coverage(),
              cg.cp_reordered.get_inst_coverage(), cg.x_dir_burst_size.get_inst_coverage(),
              cg.x_burst_len.get_inst_coverage(), cg.x_dir_region.get_inst_coverage(),
              cg.x_dir_reordered.get_inst_coverage(), cg.x_dir_outstanding.get_inst_coverage()), UVM_LOW)
  endfunction

endclass : axi4_coverage
