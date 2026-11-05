//=============================================================================
// axi4_mem_scoreboard.sv
//
// Byte-accurate memory model that tolerates exactly the non-determinism AXI
// allows and nothing more.
//
// AXI4 gives no ordering between the read and write channels, and a slave
// may sample read data at any time between the AR handshake and the R beat.
// So for each byte of each read beat the legal values are:
//     value(byte) just before the AR handshake
//   U values written to that byte by W beats accepted in [t_AR, t_R(beat)]
// The model keeps a time-stamped write history per byte (fed beat-by-beat by
// the monitor) and checks the observed byte is in that set. If the set has a
// single element the check is exact; reads whose window overlaps a write to
// the same byte are counted as "ambiguous" and covered (old vs new value).
//
// Also checked: BRESP / RRESP per region, ROM contents, beat counts.
//=============================================================================
`uvm_analysis_imp_decl(_txn)
`uvm_analysis_imp_decl(_wbeat)

class axi4_mem_scoreboard extends uvm_component;
  `uvm_component_utils(axi4_mem_scoreboard)

  uvm_analysis_imp_txn   #(axi4_txn,   axi4_mem_scoreboard) txn_export;
  uvm_analysis_imp_wbeat #(axi4_wbeat, axi4_mem_scoreboard) wbeat_export;

  typedef struct { realtime t; bit [7:0] v; } wr_ev_t;
  local wr_ev_t hist [int][$];

  realtime prune_window = 200us;     // must exceed the longest read lifetime
  int unsigned max_error_prints = 20;

  int unsigned n_wr, n_rd, n_rd_beats, n_bytes, n_ambiguous, n_errors;
  bit s_amb_old, s_amb_new;

  covergroup cg_race;
    option.per_instance = 1;
    cp_old: coverpoint s_amb_old { bins hit = {1}; }   // read returned the pre-write value
    cp_new: coverpoint s_amb_new { bins hit = {1}; }   // read returned the in-flight write
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    txn_export   = new("txn_export", this);
    wbeat_export = new("wbeat_export", this);
    cg_race = new();
  endfunction

  local function void err(string msg);
    n_errors++;
    if (n_errors <= max_error_prints) `uvm_error("MEM_SB", msg)
  endfunction

  //--------------------------------------------------------------------------
  function void write_wbeat(axi4_wbeat b);
    if (!b.ram) return;                         // ROM / unmapped writes must be dropped
    for (int i = 0; i < 4; i++) if (b.strb[i]) begin
      int ba = int'({b.addr[15:2], 2'(i)});
      hist[ba].push_back('{b.t, b.data[8*i +: 8]});
      while (hist[ba].size() > 2 && hist[ba][1].t < b.t - prune_window) void'(hist[ba].pop_front());
    end
  endfunction

  // legal values of byte 'ba' for a read sampled somewhere in [t0, t1]
  local function void candidates(int ba, realtime t0, realtime t1, ref bit [7:0] vals[$]);
    bit [7:0] base = 8'h00;
    vals.delete();
    if (hist.exists(ba))
      foreach (hist[ba][k]) begin
        if (hist[ba][k].t < t0)       base = hist[ba][k].v;
        else if (hist[ba][k].t <= t1) vals.push_back(hist[ba][k].v);
      end
    vals.push_front(base);
  endfunction

  //--------------------------------------------------------------------------
  function void write_txn(axi4_txn t);
    if (t.dir == AXI4_WRITE) check_write(t);
    else                     check_read(t);
  endfunction

  local function bit [1:0] exp_resp(bit [15:0] a, bit is_write);
    case (axi4_region(a))
      REG_RAM: return 2'b00;
      REG_ROM: return is_write ? 2'b10 : 2'b00;
      default: return 2'b11;
    endcase
  endfunction

  local function void check_write(axi4_txn t);
    n_wr++;
    if (t.resp[0] !== exp_resp(t.addr, 1))
      err($sformatf("BRESP %0d, expected %0d for %s", t.resp[0], exp_resp(t.addr, 1), t.convert2string()));
  endfunction

  local function void check_read(axi4_txn t);
    bit [7:0] vals[$];
    n_rd++;
    if (t.data.size() != t.beats()) begin
      err($sformatf("%0d beats returned for %s", t.data.size(), t.convert2string()));
      return;
    end
    if (t.t_beat[t.beats() - 1] - t.t_addr > prune_window)
      err("read lifetime exceeded the model's history window");
    for (int unsigned n = 0; n < t.beats(); n++) begin
      bit [15:0]    a   = t.beat_addr(n);
      bit [3:0]     ln  = axi4_lanes(a, t.size);
      axi4_region_e reg_ = axi4_region(a);
      n_rd_beats++;
      if (t.resp[n] !== exp_resp(a, 0))
        err($sformatf("RRESP %0d on beat %0d (addr %04h), expected %0d: %s", t.resp[n], n, a,
            exp_resp(a, 0), t.convert2string()));
      if (reg_ == REG_NONE) continue;           // DECERR data is undefined
      for (int i = 0; i < 4; i++) if (ln[i]) begin
        int       ba  = int'({a[15:2], 2'(i)});
        bit [7:0] obs = t.data[n][8*i +: 8];
        n_bytes++;
        if (reg_ == REG_ROM) begin
          if (obs !== axi4_rom_byte(16'(ba)))
            err($sformatf("ROM byte %04h read %02h, expected %02h: %s beat %0d", ba, obs,
                axi4_rom_byte(16'(ba)), t.convert2string(), n));
          continue;
        end
        candidates(ba, t.t_addr, t.t_beat[n], vals);
        if (!(obs inside {vals})) begin
          string s = "";
          foreach (vals[k]) s = {s, $sformatf(" %02h", vals[k])};
          err($sformatf("byte %04h read %02h, legal value(s):%s - %s beat %0d", ba, obs, s,
              t.convert2string(), n));
        end else if (vals.size() > 1) begin
          n_ambiguous++;
          s_amb_old = (obs == vals[0]);
          s_amb_new = (obs != vals[0]);
          cg_race.sample();
        end
      end
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("MEM_SB", $sformatf("checked %0d writes, %0d reads (%0d beats, %0d bytes, %0d in read/write race windows), %0d errors",
              n_wr, n_rd, n_rd_beats, n_bytes, n_ambiguous, n_errors), UVM_LOW)
    `uvm_info("COV", $sformatf("Read/write race coverage: %0.2f%%", cg_race.get_inst_coverage()), UVM_LOW)
  endfunction

endclass : axi4_mem_scoreboard
