//=============================================================================
// axi4_mem_scoreboard.sv
//
// Byte-accurate memory model that tolerates exactly the non-determinism AXI
// allows and nothing more. It is fed every write beat with its handshake time
// (monitor wbeat_ap) and every completed burst (monitor ap).
//
// BLACK-BOX READ CHECK (default; uses only what is visible on the bus)
//   AXI4 gives no ordering between the read and write channels, so a slave
//   may sample memory for a read beat at any clock after the AR handshake,
//   up to the clock it puts that beat on RVALID. From then on the beat is
//   frozen (A3.2.1), so a write accepted while the beat waits for RREADY
//   must NOT show up in it. For every beat:
//     window      = [t_AR, t_first_RVALID)
//     state S(c)  = memory after every write accepted up to instant c
//     legal beat  = S(c) on ALL of its byte lanes for ONE instant c in the window
//   Checking the whole beat at one instant catches torn reads (every byte is
//   a legal value on its own, but the bytes come from different times).
//   A write accepted on the very clock the slave reads memory is the one case
//   a black box cannot decide (read-before-write or write-before-read is the
//   slave's own choice), so the window keeps that clock: 1 clock of tolerance.
//
// WHITE-BOX READ CHECK (optional; on when the env connects the slave probe)
//   The probe gives only the exact clock each beat read memory (r_launch).
//   Address and data are still this model's: beat address from the VIP's
//   own axi4_beat_addr() (written independently of the RTL's next_addr()),
//   data from the write history; the DUT's internal address or data are
//   never used. This slave reads before it writes on the same clock, so the
//   expected value is unique: every write accepted strictly before that clock.
//   It also checks the timing assumption itself: RVALID must first be seen
//   exactly one clock after the read (no off-by-one between probe, monitor
//   and RTL sampling).
//
// TIMING (all times are monitor/probe clocking-block samples, #1step before
// the edge they are stamped with):
//   edge tA      AR handshake sampled                  -> t_AR = tA
//   edge tw      W handshake sampled; RAM written by the RTL on this edge
//   edge tl      r_launch sampled; R register loads RAM (before tw == tl lands)
//   edge tl+1clk RVALID first sampled high             -> t_first_RVALID
//   edge th      R handshake sampled (th >= t_first_RVALID)
//   so the exact value = writes with tw < tl; black-box window = [tA, tl+1clk)
//
// LEGACY READ CHECK (+SB_LEGACY; kept only to compare before / after)
//   The original check: byte by byte, window [t_AR, t_R handshake].
//
// Also checked: BRESP / RRESP per region, ROM contents, beat counts.
//
// Error IDs: MEM_SB_BEAT black-box data, MEM_SB_WB white-box data / timing,
// MEM_SB_LEGACY legacy data, MEM_SB responses / ROM / beat counts.
//
// Reset: the slave's spec keeps RAM contents through ARESETn (only protocol
// state resets), so the write history is kept; read beats the slave had
// launched but dropped are forgotten. Reads after a reset of data written
// before it are counted (bytes_from_before_reset).
//
// History pruning: a byte keeps every write newer than prune_window plus the
// last one before it. A read only needs writes from just before its AR
// onwards, so pruning is safe while every read finishes within prune_window
// of its AR - checked per read, and the longest read is reported.
//=============================================================================
`uvm_analysis_imp_decl(_txn)
`uvm_analysis_imp_decl(_wbeat)
`uvm_analysis_imp_decl(_launch)
`uvm_analysis_imp_decl(_reset)

class axi4_mem_scoreboard extends uvm_component;
  `uvm_component_utils(axi4_mem_scoreboard)

  uvm_analysis_imp_txn    #(axi4_txn,         axi4_mem_scoreboard) txn_export;
  uvm_analysis_imp_wbeat  #(axi4_wbeat,       axi4_mem_scoreboard) wbeat_export;
  uvm_analysis_imp_launch #(axi4_read_launch, axi4_mem_scoreboard) launch_export;
  uvm_analysis_imp_reset  #(int unsigned,     axi4_mem_scoreboard) reset_export;

  typedef struct { realtime t; bit [7:0] v; } wr_ev_t;
  local wr_ev_t  hist [int][$];             // per byte address, oldest first
  local realtime launch_t [int unsigned];   // white-box: R-beat number -> clock it read memory
  local realtime clk_period;                // measured by the probe
  local realtime last_reset_t = -1.0;

  // knobs
  bit          whitebox_en;                 // set by the env when the slave probe is connected
  bit          legacy_check;                // +SB_LEGACY
  bit          wb_write_first;              // +SB_WB_SELFTEST_WRITE_FIRST: checker self-test, MUST fail
  realtime     prune_window = 200us;
  int unsigned max_error_prints = 20;

  // statistics
  int unsigned n_wr, n_rd, n_rd_beats, n_bytes, n_errors;
  int unsigned n_race_bytes;     // RAM bytes whose window held at least one write to them
  int unsigned n_race_beats;     // beats with more than one legal value
  int unsigned n_waited;         // beats that sat on the bus waiting for RREADY
  int unsigned n_late_write;     // ... and a write to their lanes landed while they waited
  int unsigned n_wb_beats;       // RAM beats checked against the exact white-box value
  int unsigned n_same_clock;     // ... whose word was also written on the clock it was read
  realtime     max_lifetime;     // longest AR -> last R beat
  int unsigned n_resets;
  int unsigned n_pre_reset;      // RAM bytes read after a reset whose value was written before it

  bit s_amb_old, s_amb_new;
  covergroup cg_race;
    option.per_instance = 1;
    cp_old: coverpoint s_amb_old { bins hit = {1}; }   // read returned the state before the write
    cp_new: coverpoint s_amb_new { bins hit = {1}; }   // read returned a state after the write
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    txn_export    = new("txn_export", this);
    wbeat_export  = new("wbeat_export", this);
    launch_export = new("launch_export", this);
    reset_export  = new("reset_export", this);
    cg_race = new();
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    legacy_check   = $test$plusargs("SB_LEGACY");
    wb_write_first = $test$plusargs("SB_WB_SELFTEST_WRITE_FIRST");
  endfunction

  local function void err(string id, string msg);
    n_errors++;
    if (n_errors <= max_error_prints) `uvm_error(id, msg)
  endfunction

  //--------------------------------------------------------------------------
  // inputs
  //--------------------------------------------------------------------------
  function void write_wbeat(axi4_wbeat b);
    if (!b.ram) return;                         // ROM / unmapped writes must be dropped
    for (int i = 0; i < 4; i++) if (b.strb[i]) begin
      int ba = int'({b.addr[15:2], 2'(i)});
      hist[ba].push_back('{b.t, b.data[8*i +: 8]});
      while (hist[ba].size() > 2 && hist[ba][1].t < b.t - prune_window) void'(hist[ba].pop_front());
    end
  endfunction

  function void write_launch(axi4_read_launch l);
    launch_t[l.index] = l.t;
    clk_period        = l.period;
  endfunction

  function void write_reset(int unsigned dropped);
    n_resets++;
    last_reset_t = $realtime;
    launch_t.delete();                          // launched beats the slave dropped
  endfunction

  function void write_txn(axi4_txn t);
    if (t.dir == AXI4_WRITE) check_write(t);
    else                     check_read(t);
  endfunction

  //--------------------------------------------------------------------------
  // memory model queries
  //--------------------------------------------------------------------------
  // value of byte 'ba' after every write accepted before 'limit'
  // (and also the one accepted exactly at 'limit' if 'inclusive')
  local function bit [7:0] byte_value(int ba, realtime limit, bit inclusive);
    bit [7:0] v = 8'h00;
    if (hist.exists(ba))
      foreach (hist[ba][k]) begin
        if (hist[ba][k].t < limit || (inclusive && hist[ba][k].t == limit)) v = hist[ba][k].v;
        else break;
      end
    return v;
  endfunction

  // the same for the byte lanes 'ln' of the word at 'word' (other lanes 0)
  local function bit [31:0] word_value(int word, bit [3:0] ln, realtime limit, bit inclusive);
    bit [31:0] w = '0;
    for (int i = 0; i < 4; i++) if (ln[i]) w[8*i +: 8] = byte_value(word + i, limit, inclusive);
    return w;
  endfunction

  local function bit [31:0] lane_mask(bit [3:0] ln);
    bit [31:0] m = '0;
    for (int i = 0; i < 4; i++) if (ln[i]) m[8*i +: 8] = 8'hFF;
    return m;
  endfunction

  local function bit [1:0] exp_resp(bit [15:0] a, bit is_write);
    case (axi4_region(a))
      REG_RAM: return 2'b00;
      REG_ROM: return is_write ? 2'b10 : 2'b00;
      default: return 2'b11;
    endcase
  endfunction

  //--------------------------------------------------------------------------
  // writes
  //--------------------------------------------------------------------------
  local function void check_write(axi4_txn t);
    n_wr++;
    if (t.resp[0] !== exp_resp(t.addr, 1))
      err("MEM_SB", $sformatf("BRESP %0d, expected %0d for %s", t.resp[0], exp_resp(t.addr, 1), t.convert2string()));
  endfunction

  //--------------------------------------------------------------------------
  // reads
  //--------------------------------------------------------------------------
  local function void check_read(axi4_txn t);
    realtime life;
    n_rd++;
    if (t.data.size() != t.beats()) begin
      err("MEM_SB", $sformatf("%0d beats returned for %s", t.data.size(), t.convert2string()));
      return;
    end
    life = t.t_beat[t.beats() - 1] - t.t_addr;
    if (life > max_lifetime) max_lifetime = life;
    if (life > prune_window)
      err("MEM_SB", $sformatf("read lifetime %0.0fns exceeded the model's history window: %s",
          life / 1ns, t.convert2string()));
    for (int unsigned n = 0; n < t.beats(); n++) check_read_beat(t, n);
  endfunction

  local function void check_read_beat(axi4_txn t, int unsigned n);
    bit [15:0]    a    = t.beat_addr(n);
    bit [3:0]     ln   = axi4_lanes(a, t.size);
    axi4_region_e reg_ = axi4_region(a);
    int           word = int'({a[15:2], 2'b00});
    n_rd_beats++;
    if (t.t_beat[n] > t.t_first_valid[n]) n_waited++;
    if (t.resp[n] !== exp_resp(a, 0))
      err("MEM_SB", $sformatf("RRESP %0d on beat %0d (addr %04h), expected %0d: %s", t.resp[n], n, a,
          exp_resp(a, 0), t.convert2string()));
    case (reg_)
      REG_RAM: if (legacy_check) check_beat_legacy(t, n, word, ln);
               else              check_beat(t, n, word, ln);
      REG_ROM: check_rom(t, n, word, ln);
      default: ;                                // DECERR data is undefined
    endcase
    if (whitebox_en) check_beat_whitebox(t, n, word, ln, reg_ == REG_RAM);
  endfunction

  local function void check_rom(axi4_txn t, int unsigned n, int word, bit [3:0] ln);
    for (int i = 0; i < 4; i++) if (ln[i]) begin
      bit [7:0] obs = t.data[n][8*i +: 8];
      n_bytes++;
      if (obs !== axi4_rom_byte(16'(word + i)))
        err("MEM_SB", $sformatf("ROM byte %04h read %02h, expected %02h: %s beat %0d", word + i, obs,
            axi4_rom_byte(16'(word + i)), t.convert2string(), n));
    end
  endfunction

  // Black-box: the beat must equal the memory state at ONE instant in
  // [t_AR, t_first_RVALID) on all of its lanes.
  local function void check_beat(axi4_txn t, int unsigned n, int word, bit [3:0] ln);
    realtime   t0   = t.t_addr;
    realtime   t1   = t.t_first_valid[n];
    bit [31:0] obs  = t.data[n] & lane_mask(ln);
    realtime   cuts[$];               // instants at which a lane of this word was written in the window
    bit [31:0] states[$];             // the legal beat values, oldest first
    bit        late = 0;
    int        match = -1;

    for (int i = 0; i < 4; i++) if (ln[i]) begin
      bit      in_window = 0;
      realtime last_before = -1.0;
      n_bytes++;
      if (hist.exists(word + i))
        foreach (hist[word + i][k]) begin
          realtime tw = hist[word + i][k].t;
          if (tw < t0) last_before = tw;
          else if (tw < t1) begin cuts.push_back(tw); in_window = 1; end
          else if (tw <= t.t_beat[n]) late = 1;                 // landed while the beat waited
        end
      n_race_bytes += in_window;
      if (last_reset_t >= 0 && t0 > last_reset_t && last_before >= 0 && last_before < last_reset_t)
        n_pre_reset++;
    end
    n_late_write += late;

    cuts.sort();
    states.push_back(word_value(word, ln, t0, 0));               // state just before the AR
    foreach (cuts[k])
      if (k == 0 || cuts[k] != cuts[k - 1]) states.push_back(word_value(word, ln, cuts[k], 1));
    for (int k = 0; k < states.size(); k++)
      if (states[k] == obs) begin match = k; break; end

    if (match < 0) begin
      // each byte legal on its own, but no single instant fits: torn read
      bit    torn = 1;
      string s    = "";
      for (int i = 0; i < 4; i++) if (ln[i]) begin
        bit ok = 0;
        foreach (states[k]) if (states[k][8*i +: 8] == obs[8*i +: 8]) ok = 1;
        torn &= ok;
      end
      foreach (states[k]) s = {s, $sformatf(" %08h", states[k])};
      err("MEM_SB_BEAT", $sformatf("%s word %04h read %08h (lanes %b), legal beat value(s):%s - %s beat %0d",
          torn ? "TORN READ (bytes from different instants):" : "read data outside its window:",
          word, obs, ln, s, t.convert2string(), n));
      return;
    end
    foreach (states[k]) if (states[k] != states[0]) begin
      n_race_beats++;
      s_amb_old = (match == 0);
      s_amb_new = (match != 0);
      cg_race.sample();
      break;
    end
  endfunction

  // Legacy (before this change): every byte on its own, window [t_AR, t_R handshake]
  local function void check_beat_legacy(axi4_txn t, int unsigned n, int word, bit [3:0] ln);
    for (int i = 0; i < 4; i++) if (ln[i]) begin
      bit [7:0] obs  = t.data[n][8*i +: 8];
      bit [7:0] vals[$];
      vals.push_back(byte_value(word + i, t.t_addr, 0));
      if (hist.exists(word + i))
        foreach (hist[word + i][k])
          if (hist[word + i][k].t >= t.t_addr && hist[word + i][k].t <= t.t_beat[n])
            vals.push_back(hist[word + i][k].v);
      n_bytes++;
      if (vals.size() > 1) n_race_bytes++;
      if (!(obs inside {vals}))
        err("MEM_SB_LEGACY", $sformatf("byte %04h read %02h, not a legal value: %s beat %0d", word + i, obs,
            t.convert2string(), n));
    end
  endfunction

  // White-box: the slave read memory on clock tl and sees every write
  // accepted strictly before it (read-before-write on the same clock).
  local function void check_beat_whitebox(axi4_txn t, int unsigned n, int word, bit [3:0] ln, bit ram);
    int unsigned idx = t.r_beat_index[n];
    realtime     tl;
    bit [31:0]   obs, expected;
    bit          same_clock = 0;
    if (!launch_t.exists(idx)) begin
      err("MEM_SB_WB", $sformatf("R beat #%0d (%s beat %0d) was never launched by the slave", idx,
          t.convert2string(), n));
      return;
    end
    tl = launch_t[idx];
    launch_t.delete(idx);
    if (!(tl > t.t_addr && t.t_first_valid[n] - tl == clk_period)) begin
      err("MEM_SB_WB", $sformatf({"R beat #%0d: read memory at %0.0fns, AR at %0.0fns, RVALID first seen at %0.0fns; ",
          "expected AR < read and RVALID exactly one clock (%0.0fns) after the read: %s beat %0d"},
          idx, tl / 1ns, t.t_addr / 1ns, t.t_first_valid[n] / 1ns, clk_period / 1ns, t.convert2string(), n));
      return;
    end
    if (!ram) return;
    n_wb_beats++;
    obs      = t.data[n] & lane_mask(ln);
    expected = word_value(word, ln, tl, wb_write_first);
    if (obs != expected)
      err("MEM_SB_WB", $sformatf("word %04h read %08h (lanes %b), expected exactly %08h = memory on the clock it was read (%0.0fns): %s beat %0d",
          word, obs, ln, expected, tl / 1ns, t.convert2string(), n));
    for (int i = 0; i < 4; i++) if (ln[i] && hist.exists(word + i))
      foreach (hist[word + i][k]) if (hist[word + i][k].t == tl) same_clock = 1;
    n_same_clock += same_clock;
    if (same_clock && n_same_clock <= 3)        // a few worked examples of the timing, for the log
      `uvm_info("MEM_SB_WB", $sformatf({"same-clock read/write on word %04h: AR %0.0fns, memory read and W ",
                "accepted %0.0fns, RVALID first %0.0fns, handshake %0.0fns; read %08h = before the write, ",
                "after it would be %08h"}, word, t.t_addr / 1ns, tl / 1ns, t.t_first_valid[n] / 1ns,
                t.t_beat[n] / 1ns, obs, word_value(word, ln, tl, 1)), UVM_LOW)
  endfunction

  //--------------------------------------------------------------------------
  function void check_phase(uvm_phase phase);
    if (whitebox_en && launch_t.size() != 0)
      err("MEM_SB_WB", $sformatf("the slave launched %0d R beats that never completed on the bus", launch_t.size()));
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("MEM_SB", $sformatf("checked %0d writes, %0d reads (%0d beats, %0d bytes, %0d in read/write race windows), %0d errors",
              n_wr, n_rd, n_rd_beats, n_bytes, n_race_bytes, n_errors), UVM_LOW)
    `uvm_info("MEM_SB", $sformatf({"read check=%s race_beats=%0d waited_beats=%0d late_write_beats=%0d ",
              "whitebox_beats=%0d same_clock_rw=%0d longest_read=%0.0fns history=%0.0fns ",
              "resets=%0d bytes_from_before_reset=%0d"},
              legacy_check ? "legacy-byte" : (whitebox_en ? "beat+whitebox" : "beat"),
              n_race_beats, n_waited, n_late_write, n_wb_beats, n_same_clock,
              max_lifetime / 1ns, prune_window / 1ns, n_resets, n_pre_reset), UVM_LOW)
    `uvm_info("COV", $sformatf("Read/write race coverage: %0.2f%%", cg_race.get_inst_coverage()), UVM_LOW)
  endfunction

endclass : axi4_mem_scoreboard
