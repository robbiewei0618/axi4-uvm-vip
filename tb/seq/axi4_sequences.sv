//=============================================================================
// axi4_sequences.sv
//
// Sequences hand bursts to the pipelined driver without waiting, so many are
// in flight at once; wait_all() blocks until every burst sent has completed.
//=============================================================================
class axi4_base_seq extends uvm_sequence #(axi4_txn);
  `uvm_object_utils(axi4_base_seq)

  protected axi4_txn sent[$];

  function new(string name = "axi4_base_seq");
    super.new(name);
  endfunction

  task send(axi4_txn t);
    start_item(t);
    finish_item(t);
    sent.push_back(t);
  endtask

  task wait_all();
    foreach (sent[i]) while (!sent[i].done) #10ns;
    sent.delete();
  endtask

  // randomised burst
  task send_random(axi4_dir_e dir, axi4_profile_e prof, bit [15:0] lo = 16'h0100, bit [15:0] hi = 16'h013F);
    axi4_txn t = axi4_txn::type_id::create("t");
    t.profile = prof;
    t.win_lo  = lo;
    t.win_hi  = hi;
    if (!t.randomize() with { dir == local::dir; })
      `uvm_fatal("SEQ", "axi4_txn randomize failed")
    send(t);
  endtask

  // fully specified burst (directed); data / strobes / gaps still random
  task send_directed(axi4_dir_e dir, bit [3:0] id, bit [15:0] addr, int unsigned beats,
                     bit [2:0] size, bit [1:0] burst);
    axi4_txn t = axi4_txn::type_id::create("t");
    t.dir = dir; t.id = id; t.addr = addr; t.len = 8'(beats - 1); t.size = size; t.burst = burst;
    t.cache = 4'b0011; t.prot = 3'($urandom()); t.qos = 4'($urandom()); t.addr_delay = 0;
    t.post_randomize();
    send(t);
  endtask

  task write_then_read(bit [3:0] id, bit [15:0] addr, int unsigned beats, bit [2:0] size, bit [1:0] burst);
    send_directed(AXI4_WRITE, id, addr, beats, size, burst);
    wait_all();
    send_directed(AXI4_READ, id + 1, addr, beats, size, burst);
    wait_all();
  endtask
endclass : axi4_base_seq

//----------------------------------------------------------------------------
class axi4_random_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_random_seq)
  int unsigned   num_txns  = 200;
  int unsigned   write_pct = 50;
  axi4_profile_e profile   = PROF_RANDOM;
  function new(string name = "axi4_random_seq"); super.new(name); endfunction
  task body();
    repeat (num_txns)
      send_random(($urandom_range(99) < write_pct) ? AXI4_WRITE : AXI4_READ, profile);
    wait_all();
  endtask
endclass

//----------------------------------------------------------------------------
// directed: every burst type / size / alignment corner, write then read back
//----------------------------------------------------------------------------
class axi4_directed_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_directed_seq)
  function new(string name = "axi4_directed_seq"); super.new(name); endfunction
  task body();
    // single beats of every size, aligned
    write_then_read(4'h0, 16'h0010, 1, 3'd0, 2'b01);
    write_then_read(4'h1, 16'h0012, 1, 3'd1, 2'b01);
    write_then_read(4'h2, 16'h0014, 1, 3'd2, 2'b01);
    // narrow / unaligned INCR (first beat partial)
    write_then_read(4'h3, 16'h0101, 4, 3'd2, 2'b01);
    write_then_read(4'h4, 16'h0203, 5, 3'd1, 2'b01);
    write_then_read(4'h5, 16'h0305, 9, 3'd0, 2'b01);
    // WRAP: start in the middle of the window so the address wraps
    write_then_read(4'h6, 16'h0408, 4,  3'd2, 2'b10);
    write_then_read(4'h7, 16'h0534, 8,  3'd2, 2'b10);
    write_then_read(4'h8, 16'h063C, 16, 3'd2, 2'b10);
    write_then_read(4'h9, 16'h0706, 4,  3'd1, 2'b10);
    write_then_read(4'hA, 16'h0805, 8,  3'd0, 2'b10);
    write_then_read(4'hB, 16'h0900, 2,  3'd2, 2'b10);   // starts on the boundary: no wrap
    // FIXED (same address every beat; narrow too)
    write_then_read(4'hC, 16'h0A00, 4,  3'd2, 2'b00);
    write_then_read(4'hD, 16'h0A11, 16, 3'd0, 2'b00);
    // maximum length and 4 KB-boundary endings
    write_then_read(4'hE, 16'h1000, 256, 3'd2, 2'b01);
    write_then_read(4'hF, 16'h1F00, 64,  3'd2, 2'b01);  // ends exactly at 0x2000
    write_then_read(4'h1, 16'h2FFE, 1,   3'd1, 2'b01);  // last halfword of a page
    write_then_read(4'h2, 16'h3F01, 255, 3'd0, 2'b01);  // ends exactly at 0x4000
    // ROM (write -> SLVERR, read -> pattern) and unmapped (DECERR)
    write_then_read(4'h3, 16'hA010, 8,  3'd2, 2'b01);
    write_then_read(4'h4, 16'hA7F0, 4,  3'd2, 2'b10);
    write_then_read(4'h5, 16'hC000, 4,  3'd2, 2'b01);
    write_then_read(4'h6, 16'hFFFC, 1,  3'd2, 2'b01);
    // last RAM word / first ROM word
    write_then_read(4'h7, 16'h9FFC, 1,  3'd2, 2'b01);
  endtask
endclass

//----------------------------------------------------------------------------
// out-of-order: many IDs in flight, and same-ID streams that must stay ordered
//----------------------------------------------------------------------------
class axi4_ooo_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_ooo_seq)
  int unsigned rounds = 40;
  function new(string name = "axi4_ooo_seq"); super.new(name); endfunction
  task body();
    for (int r = 0; r < rounds; r++) begin
      // long then short reads with distinct IDs: the short ones overtake
      send_directed(AXI4_READ, 4'(r),     16'h2000 + 16'(r * 64), 16, 3'd2, 2'b01);
      send_directed(AXI4_READ, 4'(r + 1), 16'h3000 + 16'(r * 16), 1,  3'd2, 2'b01);
      send_directed(AXI4_READ, 4'(r + 2), 16'h3400 + 16'(r * 16), 2,  3'd2, 2'b01);
      send_directed(AXI4_READ, 4'(r + 3), 16'h3800 + 16'(r * 16), 4,  3'd2, 2'b10);
      // a same-ID stream to different addresses: must return in order
      for (int k = 0; k < 4; k++)
        send_directed(AXI4_READ, 4'h9, 16'h4000 + 16'(r * 64 + k * 16), 1 + k, 3'd2, 2'b01);
      // writes on distinct IDs, then on one ID
      for (int k = 0; k < 4; k++)
        send_directed(AXI4_WRITE, 4'(r + k), 16'h5000 + 16'(r * 128 + k * 32), 1 + 2 * k, 3'd2, 2'b01);
      for (int k = 0; k < 3; k++)
        send_directed(AXI4_WRITE, 4'h3, 16'h6000 + 16'(r * 64 + k * 16), 2, 3'd2, 2'b01);
      if (r % 8 == 7) wait_all();
    end
    wait_all();
  endtask
endclass

//----------------------------------------------------------------------------
// read/write races on a small window (exercises the time-window model)
//----------------------------------------------------------------------------
class axi4_race_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_race_seq)
  int unsigned num_txns = 400;
  function new(string name = "axi4_race_seq"); super.new(name); endfunction
  task body();
    for (int unsigned i = 0; i < num_txns; i++) begin
      bit [15:0] lo = 16'h0800 + 16'((i / 50) * 256);
      send_random(($urandom_range(1)) ? AXI4_WRITE : AXI4_READ, PROF_WINDOW, lo, lo + 16'h003F);
    end
    wait_all();
  endtask
endclass

//----------------------------------------------------------------------------
// knob-driven stimulus for the coverage-closure experiments (ml/)
//
// Every distribution the random profile hard-codes becomes a knob. Knobs come
// from plusargs, e.g. +K_BURST=1,6,3 +K_LEN=3,3,3,1,1 +K_BREADY=70. The
// weighted picks are made here, in procedural code, and handed to the
// constraint solver as fixed values (axi4_knob_txn), so no dist needs
// run-time weights.
//----------------------------------------------------------------------------
// A burst whose every choice is fixed by the sequence. It replaces the
// profile constraint block (c_profile) of axi4_txn, so the existing profiles
// and their random streams are untouched; the legality rules (c_legal) stay.
class axi4_knob_txn extends axi4_txn;
  `uvm_object_utils(axi4_knob_txn)

  int unsigned k_region = 0;    // 0 RAM, 1 ROM, 2 unmapped
  int unsigned k_burst  = 1;    // 0 FIXED, 1 INCR, 2 WRAP
  int unsigned k_size   = 2;    // 0 byte, 1 halfword, 2 word
  int unsigned k_len    = 0;    // length bucket, see c_profile (INCR: 1, 2-4, 5-16, 17-255, 256 beats)
  bit          k_edge4k = 0;    // INCR burst ends exactly on a 4 KB boundary
  bit          k_window = 0;    // start inside [win_lo, win_hi] (read/write races)
  int unsigned k_id_max = 15;   // IDs 0..k_id_max

  function new(string name = "axi4_knob_txn");
    super.new(name);
  endfunction

  constraint c_profile {
    sel_region == 2'(k_region);
    sel_region != 2'd3;
    k_window -> addr inside {[win_lo : win_hi]};
    (!k_window && sel_region == 0) -> addr <  16'hA000;
    (!k_window && sel_region == 1) -> addr inside {[16'hA000:16'hAFFF]};
    (!k_window && sel_region == 2) -> addr >= 16'hB000;
    id <= 4'(k_id_max);

    sel_burst == 2'(k_burst);
    burst == sel_burst;
    sel_size == 2'(k_size);
    size == sel_size;

    // the length bucket applies to every burst type (within its legal range)
    sel_len == 3'(k_len);
    (burst == 2'b01 && sel_len == 0) -> len == 8'd0;
    (burst == 2'b01 && sel_len == 1) -> len inside {[8'd1:8'd3]};
    (burst == 2'b01 && sel_len == 2) -> len inside {[8'd4:8'd15]};
    (burst == 2'b01 && sel_len == 3) -> len inside {[8'd16:8'd254]};
    (burst == 2'b01 && sel_len == 4) -> len == 8'd255;
    (burst == 2'b00 && sel_len == 0) -> len == 8'd0;                    // FIXED: 1 beat
    (burst == 2'b00 && sel_len == 1) -> len inside {[8'd1:8'd3]};       //        2-4
    (burst == 2'b00 && sel_len >= 2) -> len inside {[8'd4:8'd15]};      //        5-16
    (burst == 2'b10 && sel_len == 0) -> len == 8'd1;                    // WRAP:  2
    (burst == 2'b10 && sel_len == 1) -> len == 8'd3;                    //        4
    (burst == 2'b10 && sel_len == 2) -> len == 8'd7;                    //        8
    (burst == 2'b10 && sel_len >= 3) -> len == 8'd15;                   //        16

    (burst == 2'b01) -> end_at_4k == k_edge4k;
  }
endclass

class axi4_knobs extends uvm_object;
  `uvm_object_utils(axi4_knobs)

  int unsigned w_region[] = '{84, 8, 8};          // RAM, ROM, unmapped
  int unsigned w_burst[]  = '{1, 6, 3};           // FIXED, INCR, WRAP
  int unsigned w_size[]   = '{1, 1, 4};           // byte, halfword, word
  int unsigned w_len[]    = '{3, 3, 3, 1, 1};     // length buckets (INCR beats: 1, 2-4, 5-16, 17-255, 256)
  int unsigned edge4k_pct = 5;                    // INCR bursts ending on a 4 KB boundary
  int unsigned window_pct = 0;                    // bursts inside a 64-byte race window
  int unsigned id_max     = 15;                   // IDs 0..id_max
  int unsigned write_pct  = 50;

  function new(string name = "axi4_knobs");
    super.new(name);
  endfunction

  // "84,8,8" -> {84, 8, 8}; keeps the default if the list length is wrong
  local function void parse_list(string text, ref int unsigned weights[]);
    int unsigned values[$];
    int start = 0;
    for (int i = 0; i <= text.len(); i++) begin
      if (i == text.len() || text[i] == ",") begin
        values.push_back(text.substr(start, i - 1).atoi());
        start = i + 1;
      end
    end
    if (values.size() == weights.size())
      foreach (weights[i]) weights[i] = values[i];
    else
      `uvm_warning("KNOBS", $sformatf("ignored '%s': expected %0d values", text, weights.size()))
  endfunction

  function void from_plusargs();
    string text;
    if ($value$plusargs("K_REGION=%s", text)) parse_list(text, w_region);
    if ($value$plusargs("K_BURST=%s",  text)) parse_list(text, w_burst);
    if ($value$plusargs("K_SIZE=%s",   text)) parse_list(text, w_size);
    if ($value$plusargs("K_LEN=%s",    text)) parse_list(text, w_len);
    void'($value$plusargs("K_EDGE4K=%d", edge4k_pct));
    void'($value$plusargs("K_WINDOW=%d", window_pct));
    void'($value$plusargs("K_IDMAX=%d",  id_max));
    void'($value$plusargs("K_WRITE=%d",  write_pct));
  endfunction

  // index drawn with probability weights[i] / sum(weights)
  static function int unsigned pick(int unsigned weights[]);
    int unsigned total = 0, r;
    foreach (weights[i]) total += weights[i];
    if (total == 0) return 0;
    r = $urandom_range(total - 1);
    foreach (weights[i]) begin
      if (r < weights[i]) return i;
      r -= weights[i];
    end
    return 0;
  endfunction
endclass

class axi4_knob_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_knob_seq)
  int unsigned num_txns = 30;
  axi4_knobs   knobs;
  function new(string name = "axi4_knob_seq"); super.new(name); endfunction

  task body();
    repeat (num_txns) begin
      axi4_knob_txn t   = axi4_knob_txn::type_id::create("t");
      axi4_dir_e    dir = ($urandom_range(99) < knobs.write_pct) ? AXI4_WRITE : AXI4_READ;
      t.win_lo   = 16'h0800;
      t.win_hi   = 16'h083F;
      t.k_window = ($urandom_range(99) < knobs.window_pct);
      t.k_region = t.k_window ? 0 : axi4_knobs::pick(knobs.w_region);
      t.k_burst  = axi4_knobs::pick(knobs.w_burst);
      t.k_size   = axi4_knobs::pick(knobs.w_size);
      t.k_len    = axi4_knobs::pick(knobs.w_len);
      t.k_edge4k = !t.k_window && ($urandom_range(99) < knobs.edge4k_pct);
      t.k_id_max = knobs.id_max;
      if (!t.randomize() with { dir == local::dir; })
        `uvm_fatal("SEQ", $sformatf("knob randomize failed: region=%0d burst=%0d size=%0d len=%0d edge=%0d win=%0d",
                   t.k_region, t.k_burst, t.k_size, t.k_len, t.k_edge4k, t.k_window))
      send(t);
    end
    wait_all();
  endtask
endclass
