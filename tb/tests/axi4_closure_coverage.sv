//=============================================================================
// axi4_closure_coverage.sv  -  deeper crosses for the coverage-closure study
//
// The VIP's own covergroup (axi4_coverage) fills in a handful of short random
// runs. Real closure work is about the long tail of cross bins, so the knob
// test adds these crosses on top. Combinations the protocol forbids are
// ignore_bins named *_illegal; bins no stimulus can reach in this design
// are removed empirically by the ml/ scripts (never hit in any simulation).
//=============================================================================
class axi4_closure_coverage extends uvm_subscriber #(axi4_txn);
  `uvm_component_utils(axi4_closure_coverage)

  axi4_txn      tr;
  axi4_region_e region;
  int unsigned  nbeats;
  bit           unaligned, edge_4k;

  covergroup cg_closure;
    option.per_instance = 1;
    cp_dir:    coverpoint tr.dir;
    cp_burst:  coverpoint tr.burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
    cp_size:   coverpoint tr.size  { bins b1 = {0}; bins b2 = {1}; bins b4 = {2}; }
    cp_len:    coverpoint nbeats {
      bins one = {1}; bins two = {2}; bins four = {[3:4]}; bins eight = {[5:8]};
      bins sixteen = {[9:16]}; bins long_ = {[17:255]}; bins max = {256};
    }
    cp_region: coverpoint region;
    cp_reord:  coverpoint tr.reordered { bins yes = {1}; }
    cp_out:    coverpoint tr.outstanding_at_issue { bins low = {[1:2]}; bins mid = {[3:4]}; bins high = {[5:$]}; }
    cp_unal:   coverpoint unaligned { bins yes = {1}; }
    cp_edge:   coverpoint edge_4k   { bins yes = {1}; }

    // every legal burst shape, per direction
    x_shape: cross cp_dir, cp_burst, cp_size, cp_len {
      ignore_bins wrap_len_illegal  = binsof(cp_burst.wrap)  && binsof(cp_len) intersect {1, [17:256]};
      ignore_bins fixed_len_illegal = binsof(cp_burst.fixed) && binsof(cp_len) intersect {[17:256]};
    }
    // responses overtaken by younger ones, per burst type
    x_reorder:  cross cp_dir, cp_burst, cp_reord;
    // how many bursts were in flight when this one was issued
    x_pressure: cross cp_dir, cp_burst, cp_out {
      ignore_bins rd_high_illegal = binsof(cp_dir) intersect {AXI4_READ} && binsof(cp_out.high);
    }
    x_region:   cross cp_dir, cp_region, cp_burst;
    x_edge:     cross cp_dir, cp_size, cp_edge;
    x_unal:     cross cp_dir, cp_size, cp_unal {
      ignore_bins byte_illegal = binsof(cp_size.b1);
    }
  endgroup

  covergroup cg_closure_rd;
    option.per_instance = 1;
    cp_burst: coverpoint tr.burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
    cp_len:   coverpoint nbeats {
      bins two = {2}; bins four = {[3:4]}; bins eight = {[5:8]};
      bins sixteen = {[9:16]}; bins long_ = {[17:255]}; bins max = {256};
    }
    cp_ilv:   coverpoint tr.interleaved { bins yes = {1}; }
    x_interleave: cross cp_burst, cp_len, cp_ilv {
      ignore_bins wrap_len_illegal  = binsof(cp_burst.wrap)  && binsof(cp_len) intersect {[17:256]};
      ignore_bins fixed_len_illegal = binsof(cp_burst.fixed) && binsof(cp_len) intersect {[17:256]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_closure    = new();
    cg_closure_rd = new();
  endfunction

  function void write(axi4_txn t);
    int unsigned nb = 1 << t.size;
    tr        = t;
    nbeats    = t.beats();
    region    = axi4_region(t.addr);
    unaligned = (t.burst == 2'b01) && (t.addr % nb != 0);
    edge_4k   = (t.burst == 2'b01) && (((t.addr - t.addr % nb) % 4096) + nbeats * nb == 4096);
    cg_closure.sample();
    if (t.dir == AXI4_READ) cg_closure_rd.sample();
  endfunction
endclass : axi4_closure_coverage
