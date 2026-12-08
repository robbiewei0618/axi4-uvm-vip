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

  // single full-word write of a chosen value (data that must differ from the
  // word's previous contents, so a wrong old/new choice is always visible)
  task send_word_write(bit [3:0] id, bit [15:0] addr, bit [31:0] value);
    axi4_txn t = axi4_txn::type_id::create("t");
    t.dir = AXI4_WRITE; t.id = id; t.addr = addr; t.len = 0; t.size = 3'd2; t.burst = 2'b01;
    t.cache = 4'b0011; t.prot = 3'($urandom()); t.qos = 4'($urandom()); t.addr_delay = 0;
    t.post_randomize();
    t.data[0] = value;
    t.strb[0] = 4'hF;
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
// read data waits on the bus while the same word is written: one single-beat
// read and three single-beat writes to one word, issued together. With RREADY
// mostly low (set by the test) some writes land before the slave reads memory
// (either value is legal) and some land while the beat waits for RREADY
// (the beat must keep its old value) - the case the first-RVALID window adds.
// Every write stores {4{counter}} with a fresh counter, so each write changes
// all four bytes of the word: an old/new mix-up or a torn word is never
// hidden by equal data.
//----------------------------------------------------------------------------
class axi4_read_wait_seq extends axi4_base_seq;
  `uvm_object_utils(axi4_read_wait_seq)
  int unsigned rounds = 200;
  function new(string name = "axi4_read_wait_seq"); super.new(name); endfunction
  task body();
    bit [7:0] counter = 8'h01;
    for (int unsigned r = 0; r < rounds; r++) begin
      bit [15:0] a = 16'h0C00 + 16'((r % 16) * 4);
      send_directed(AXI4_READ, 4'h1, a, 1, 3'd2, 2'b01);
      repeat (3) begin
        send_word_write(4'h2, a, {4{counter}});
        counter++;
      end
      if (r % 2 == 1) wait_all();
    end
    wait_all();
  endtask
endclass
