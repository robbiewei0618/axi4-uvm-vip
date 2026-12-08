//=============================================================================
// axi4_coverage.sv  -  burst-level AXI4 functional coverage
//
// cg     every burst: type / size / length / alignment / region / response /
//        ID / outstanding depth / 4 KB edge / ordering / AxCACHE
// cg_wr  writes only: write-strobe kind (full, partial, a zero-strobe beat)
// cg_rd  reads only: interleaving
//
// Bins that the AXI spec or this memory map make impossible are ignore_bins
// with the reason next to them; the scoreboard / SVA still check that they
// never happen.
//=============================================================================
typedef enum int { STRB_FULL, STRB_PARTIAL, STRB_ZERO_BEAT } axi4_strb_kind_e;

class axi4_coverage extends uvm_subscriber #(axi4_txn);
  `uvm_component_utils(axi4_coverage)

  axi4_txn         tr;
  axi4_region_e    region;
  int unsigned     nbeats;
  bit              aligned, wraps, edge_4k;
  axi4_strb_kind_e strb_kind;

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
    // depth seen on the bus when the address handshake happens (incl. this one)
    cp_outstanding: coverpoint tr.outstanding_at_issue {
      bins d1 = {1}; bins d2 = {2}; bins d3 = {3}; bins d4 = {4}; bins d5 = {5}; bins d6_8 = {[6:8]};
    }
    cp_aligned:   coverpoint aligned      { bins aligned = {1}; bins unaligned = {0}; }
    cp_wraps:     coverpoint wraps        { bins yes = {1}; }
    cp_edge_4k:   coverpoint edge_4k      { bins yes = {1}; }
    cp_reordered: coverpoint tr.reordered { bins yes = {1}; }
    cp_cache:     coverpoint tr.cache {        // every AxCACHE encoding AXI4 defines (Table A4-5)
      bins dev_nonbuf = {4'b0000}; bins dev_buf = {4'b0001};
      bins norm_noncache_nonbuf = {4'b0010}; bins norm_noncache_buf = {4'b0011};
      bins wt_0110 = {4'b0110}; bins wb_0111 = {4'b0111}; bins wt_1010 = {4'b1010};
      bins wb_1011 = {4'b1011}; bins wt_1110 = {4'b1110}; bins wb_1111 = {4'b1111};
    }

    x_dir_burst_size: cross cp_dir, cp_burst, cp_size;
    x_burst_len: cross cp_burst, cp_len {
      ignore_bins wrap_illegal  = binsof(cp_burst.wrap)  && binsof(cp_len) intersect {1, [17:256]};  // WRAP: 2/4/8/16
      ignore_bins fixed_illegal = binsof(cp_burst.fixed) && binsof(cp_len) intersect {[17:256]};     // FIXED: <= 16
    }
    // a byte transfer is always aligned; WRAP must start aligned (A3.4.1)
    x_burst_size_align: cross cp_burst, cp_size, cp_aligned {
      ignore_bins byte_unaligned = binsof(cp_size.b1)   && binsof(cp_aligned.unaligned);
      ignore_bins wrap_unaligned = binsof(cp_burst.wrap) && binsof(cp_aligned.unaligned);
    }
    // the response follows from region and direction; the scoreboard checks it
    x_dir_region_resp: cross cp_dir, cp_region, cp_resp {
      ignore_bins ram_err   = binsof(cp_region) intersect {REG_RAM}  && binsof(cp_resp) intersect {2, 3};
      ignore_bins rom_rd    = binsof(cp_region) intersect {REG_ROM}  && binsof(cp_dir) intersect {AXI4_READ}
                              && binsof(cp_resp) intersect {2, 3};
      ignore_bins rom_wr    = binsof(cp_region) intersect {REG_ROM}  && binsof(cp_dir) intersect {AXI4_WRITE}
                              && binsof(cp_resp) intersect {0, 3};
      ignore_bins none_resp = binsof(cp_region) intersect {REG_NONE} && binsof(cp_resp) intersect {0, 2};
    }
    x_dir_reordered: cross cp_dir, cp_reordered;
    // reads: 4 slots + the last beat waiting in the R register = at most 5 on
    // the bus (rtl/axi4_mem_slave.sv frees a slot when its last beat launches).
    // writes: 4 AWs queued + 4 owed B responses = at most 8.
    x_dir_outstanding: cross cp_dir, cp_outstanding {
      ignore_bins rd_over_5 = binsof(cp_dir) intersect {AXI4_READ} && binsof(cp_outstanding.d6_8);
    }
    x_dir_cache: cross cp_dir, cp_cache;
  endgroup

  covergroup cg_wr;
    option.per_instance = 1;
    cp_size_w: coverpoint tr.size { bins b1 = {0}; bins b2 = {1}; bins b4 = {2}; }
    cp_strb:   coverpoint strb_kind {
      bins full = {STRB_FULL}; bins partial = {STRB_PARTIAL}; bins zero_beat = {STRB_ZERO_BEAT};
    }
    // one byte lane: its strobe is either on (full) or off (zero), never partial
    x_size_strb: cross cp_size_w, cp_strb {
      ignore_bins byte_partial = binsof(cp_size_w.b1) && binsof(cp_strb.partial);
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
    cg_wr = new();
    cg_rd = new();
  endfunction

  function void write(axi4_txn t);
    int unsigned nb = 1 << t.size;
    tr      = t;
    nbeats  = t.beats();
    region  = axi4_region(t.addr);
    aligned = (t.addr % nb == 0);
    wraps   = (t.burst == 2'b10) && (t.addr % (nb * nbeats) != 0);
    edge_4k = (t.burst == 2'b01) &&
              (((t.addr - t.addr % nb) % 4096) + nbeats * nb == 4096);
    cg.sample();
    if (t.dir == AXI4_WRITE) begin
      strb_kind = STRB_FULL;
      foreach (t.strb[n]) begin
        if (t.strb[n] == 4'b0000) strb_kind = STRB_ZERO_BEAT;
        else if (t.strb[n] != axi4_lanes(t.beat_addr(n), t.size) && strb_kind == STRB_FULL)
          strb_kind = STRB_PARTIAL;
      end
      cg_wr.sample();
    end else begin
      cg_rd.sample();
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("AXI4 burst coverage: %0.2f%%", cg.get_inst_coverage()), UVM_LOW)
    `uvm_info("COV", $sformatf("AXI4 write-strobe coverage: %0.2f%%", cg_wr.get_inst_coverage()), UVM_LOW)
    `uvm_info("COV", $sformatf("AXI4 read-interleave coverage: %0.2f%%", cg_rd.get_inst_coverage()), UVM_LOW)
    `uvm_info("COV_DETAIL", $sformatf({"dir=%0.0f burst=%0.0f size=%0.0f len=%0.0f region=%0.0f resp=%0.0f id=%0.0f ",
              "outstanding=%0.0f aligned=%0.0f wraps=%0.0f edge4k=%0.0f reordered=%0.0f cache=%0.0f | ",
              "x_dir_burst_size=%0.1f x_burst_len=%0.1f x_burst_size_align=%0.1f x_dir_region_resp=%0.1f ",
              "x_dir_reordered=%0.1f x_dir_outstanding=%0.1f x_dir_cache=%0.1f | strb=%0.0f x_size_strb=%0.1f"},
              cg.cp_dir.get_inst_coverage(), cg.cp_burst.get_inst_coverage(), cg.cp_size.get_inst_coverage(),
              cg.cp_len.get_inst_coverage(), cg.cp_region.get_inst_coverage(), cg.cp_resp.get_inst_coverage(),
              cg.cp_id.get_inst_coverage(), cg.cp_outstanding.get_inst_coverage(), cg.cp_aligned.get_inst_coverage(),
              cg.cp_wraps.get_inst_coverage(), cg.cp_edge_4k.get_inst_coverage(), cg.cp_reordered.get_inst_coverage(),
              cg.cp_cache.get_inst_coverage(),
              cg.x_dir_burst_size.get_inst_coverage(), cg.x_burst_len.get_inst_coverage(),
              cg.x_burst_size_align.get_inst_coverage(), cg.x_dir_region_resp.get_inst_coverage(),
              cg.x_dir_reordered.get_inst_coverage(), cg.x_dir_outstanding.get_inst_coverage(),
              cg.x_dir_cache.get_inst_coverage(),
              cg_wr.cp_strb.get_inst_coverage(), cg_wr.x_size_strb.get_inst_coverage()), UVM_LOW)
  endfunction

endclass : axi4_coverage
