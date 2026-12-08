//=============================================================================
// axi4_txn.sv
//
// One AXI4 burst. Legal-burst rules are class constraints (never inline: see
// the Verilator note in README), and every distribution is selected by a
// profile knob. Write data / strobes / beat gaps are filled procedurally in
// post_randomize(): arrays of up to 256 beats would be needless solver load.
//=============================================================================
typedef enum bit { AXI4_READ = 1'b0, AXI4_WRITE = 1'b1 } axi4_dir_e;

typedef enum int {
  PROF_RANDOM,    // broad mix of everything, mostly RAM
  PROF_SHORT,     // short bursts, many IDs: out-of-order / interleave pressure
  PROF_WINDOW,    // all bursts start inside [win_lo, win_hi]: read/write races
  PROF_LONG       // long INCR bursts incl. 256 beats and 4 KB-edge endings
} axi4_profile_e;

// ---- addressing helpers (VIP's own implementation, spec A3.4.1) ----
function automatic bit [15:0] axi4_beat_addr(bit [15:0] start, bit [2:0] size, bit [7:0] len,
                                             bit [1:0] burst, int unsigned n);
  int unsigned nbytes  = 1 << size;
  int unsigned beats   = int'(len) + 1;
  int unsigned aligned = start - (start % nbytes);
  int unsigned wrap_lo, wrap_hi, a;
  if (burst == 2'b00) return start;                       // FIXED
  if (burst == 2'b10) begin                               // WRAP
    wrap_lo = start - (start % (nbytes * beats));
    wrap_hi = wrap_lo + nbytes * beats;
    a = start + n * nbytes;
    while (a >= wrap_hi) a -= nbytes * beats;
    return 16'(a);
  end
  return (n == 0) ? start : 16'(aligned + n * nbytes);    // INCR
endfunction

function automatic bit [3:0] axi4_lanes(bit [15:0] a, bit [2:0] size);
  int unsigned nbytes = 1 << size;
  int unsigned first  = a % 4;
  int unsigned last   = (a - (a % nbytes) + nbytes - 1) % 4;
  bit [3:0] m = '0;
  for (int unsigned i = first; i <= last; i++) m[i] = 1'b1;
  return m;
endfunction

typedef enum int { REG_RAM, REG_ROM, REG_NONE } axi4_region_e;
function automatic axi4_region_e axi4_region(bit [15:0] a);
  if (a < 16'hA000) return REG_RAM;
  if (a < 16'hB000) return REG_ROM;
  return REG_NONE;
endfunction

function automatic bit [7:0] axi4_rom_byte(bit [15:0] a);
  return a[7:0] ^ a[15:8] ^ 8'h5A;
endfunction

class axi4_txn extends uvm_sequence_item;

  rand axi4_dir_e dir;
  rand bit [3:0]  id;
  rand bit [15:0] addr;
  rand bit [7:0]  len;
  rand bit [2:0]  size;
  rand bit [1:0]  burst;
  rand bit [3:0]  cache;
  rand bit [2:0]  prot;
  rand bit [3:0]  qos;

  bit [31:0] data[$];       // per beat (write: stimulus, read: observed)
  bit [3:0]  strb[$];       // per beat, writes only
  bit [1:0]  resp[$];       // read: per beat, write: single BRESP

  // stimulus knobs
  axi4_profile_e profile  = PROF_RANDOM;
  bit [15:0]     win_lo = 16'h0100;    // PROF_WINDOW address range (inclusive)
  bit [15:0]     win_hi = 16'h013F;
  int unsigned   full_strb_pct = 80;
  rand int unsigned addr_delay;
  int unsigned   beat_gap[$];

  // helper variables so the 4 KB rule is plain 32-bit arithmetic
  rand bit [31:0] nb32, off32;
  rand bit        end_at_4k;        // INCR burst ends exactly on a 4 KB boundary

  // monitor observations
  realtime     t_addr;
  realtime     t_beat[$];          // handshake time of each beat
  realtime     t_first_valid[$];   // reads: when RVALID first showed each beat (it may then wait for RREADY)
  int unsigned r_beat_index[$];    // reads: global R-beat number of each beat on this bus
  realtime     t_resp;
  int unsigned outstanding_at_issue;
  bit          reordered;
  bit          interleaved;

  // completion handshake with the pipelined driver
  bit done;
  bit aborted;     // completed by a reset, not by a response

  //---------------------------------------------------------------------------
  // protocol legality (always on)
  //---------------------------------------------------------------------------
  constraint c_legal {
    size  <= 3'd2;                                   // <= 32-bit bus
    burst inside {2'b00, 2'b01, 2'b10};
    nb32  == (32'd1 << size);
    off32 == ({20'd0, addr[11:0]} & ~(nb32 - 32'd1)); // aligned offset in 4 KB page
    (burst == 2'b10) -> (len inside {8'd1, 8'd3, 8'd7, 8'd15} &&
                         ({16'd0, addr} & (nb32 - 32'd1)) == 32'd0);
    (burst == 2'b00) -> (len <= 8'd15);
`ifndef TB_BUG_4K
    (burst == 2'b01) -> (off32 + ({24'd0, len} + 32'd1) * nb32 <= 32'd4096);
`endif
    (burst == 2'b01 && end_at_4k) -> (off32 + ({24'd0, len} + 32'd1) * nb32 == 32'd4096);
    (burst != 2'b01) -> !end_at_4k;
  }
  // AxCACHE: any encoding the spec defines (AXI4 Table A4-5; the reserved
  // codes 0100, 0101, 1000, 1001, 1100, 1101 are never driven). The slave is a
  // plain memory and must ignore it, like QoS and PROT, which are free.
  constraint c_attr {
    cache inside {4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0110,
                  4'b0111, 4'b1010, 4'b1011, 4'b1110, 4'b1111};
  }

  //---------------------------------------------------------------------------
  // profiles (class-level dist only)
  //---------------------------------------------------------------------------
  // Weights live ONLY on dedicated selector variables that are mapped to
  // ranges by implications. Two Verilator 5.054 dist limitations were found
  // while bringing this up (docs/bug_log.md): an unconditioned len dist
  // fights the WRAP/FIXED rules and skews the burst mix, and dists placed
  // directly on addr and burst together made ~20 % of randomize() calls
  // fail although the constraint set was satisfiable.
  rand bit [1:0] sel_region, sel_burst, sel_size, sel_wlen;
  rand bit [2:0] sel_len;
  rand bit       sel_flen;

  constraint c_profile {
    // ---- region (RANDOM: 84 % RAM, 8 % ROM, 8 % unmapped) ----
    (profile == PROF_RANDOM) -> sel_region dist { 0 := 84, 1 := 8, 2 := 8 };
    (profile != PROF_RANDOM) -> sel_region == 0;
    (profile == PROF_WINDOW) -> addr inside {[win_lo : win_hi]};
    (profile != PROF_WINDOW && sel_region == 0) -> addr <  16'hA000;
    (profile != PROF_WINDOW && sel_region == 1) -> addr inside {[16'hA000:16'hAFFF]};
    (profile != PROF_WINDOW && sel_region == 2) -> addr >= 16'hB000;
    sel_region != 2'd3;

    // ---- burst type ----
    (profile == PROF_RANDOM) -> sel_burst dist { 0 := 1, 1 := 6, 2 := 3 };
    (profile == PROF_SHORT)  -> sel_burst dist { 1 := 7, 2 := 3 };
    (profile == PROF_WINDOW) -> sel_burst dist { 0 := 1, 1 := 6, 2 := 3 };
    (profile == PROF_LONG)   -> sel_burst == 1;
    burst == sel_burst;

    // ---- transfer size (RANDOM: 1/6 byte, 1/6 halfword, 2/3 word) ----
    (profile == PROF_RANDOM) -> sel_size dist { 0 := 1, 1 := 1, 2 := 4 };
    (profile != PROF_RANDOM) -> sel_size dist { 0 := 1, 1 := 1, 2 := 8 };
    size == sel_size;

    // ---- INCR length buckets: 0:1 beat 1:2-4 2:5-16 3:17-255 4:256 5:5-8 6:33-255 ----
    (profile == PROF_RANDOM) -> sel_len dist { 0 := 3, 1 := 3, 2 := 3, 3 := 1, 4 := 1 };
    (profile == PROF_SHORT)  -> sel_len dist { 0 := 2, 1 := 5, 5 := 3 };
    (profile == PROF_WINDOW) -> sel_len dist { 0 := 3, 1 := 4, 5 := 3 };
    (profile == PROF_LONG)   -> sel_len dist { 6 := 2, 4 := 2 };
    (burst == 2'b01 && sel_len == 0) -> len == 8'd0;
    (burst == 2'b01 && sel_len == 1) -> len inside {[8'd1:8'd3]};
    (burst == 2'b01 && sel_len == 2) -> len inside {[8'd4:8'd15]};
    (burst == 2'b01 && sel_len == 3) -> len inside {[8'd16:8'd254]};
    (burst == 2'b01 && sel_len == 4) -> len == 8'd255;
    (burst == 2'b01 && sel_len == 5) -> len inside {[8'd4:8'd7]};
    (burst == 2'b01 && sel_len == 6) -> len inside {[8'd32:8'd254]};
    sel_len != 3'd7;

    // ---- WRAP lengths 2/4/8/16 uniformly, FIXED 1 or 2-16 beats ----
    sel_wlen dist { 0 := 1, 1 := 1, 2 := 1, 3 := 1 };
    (burst == 2'b10) -> len == ((8'd2 << sel_wlen) - 8'd1);
    sel_flen dist { 0 := 1, 1 := 3 };
    (burst == 2'b00 && !sel_flen) -> len == 8'd0;
    (burst == 2'b00 &&  sel_flen) -> len inside {[8'd1:8'd15]};
    (profile == PROF_WINDOW) -> len <= 8'd7;

    // ---- INCR bursts ending exactly on a 4 KB boundary ----
    (profile == PROF_RANDOM && burst == 2'b01) -> end_at_4k dist { 1 := 1, 0 := 19 };
    (profile == PROF_LONG) -> end_at_4k dist { 1 := 1, 0 := 2 };
    (profile inside {PROF_SHORT, PROF_WINDOW}) -> !end_at_4k;
  }

  constraint c_timing { addr_delay dist { 0 := 6, [1:3] :/ 3, [4:8] :/ 1 }; }

  `uvm_object_utils_begin(axi4_txn)
    `uvm_field_enum(axi4_dir_e, dir, UVM_DEFAULT)
    `uvm_field_int(id,    UVM_DEFAULT | UVM_HEX)
    `uvm_field_int(addr,  UVM_DEFAULT | UVM_HEX)
    `uvm_field_int(len,   UVM_DEFAULT)
    `uvm_field_int(size,  UVM_DEFAULT)
    `uvm_field_int(burst, UVM_DEFAULT)
  `uvm_object_utils_end

  function new(string name = "axi4_txn");
    super.new(name);
  endfunction

  function int unsigned beats();
    return int'(len) + 1;
  endfunction

  function bit [15:0] beat_addr(int unsigned n);
    return axi4_beat_addr(addr, size, len, burst, n);
  endfunction

  // fill write data, strobes (inside valid lanes) and beat gaps
  function void post_randomize();
    data.delete(); strb.delete(); resp.delete(); beat_gap.delete();
    for (int unsigned n = 0; n < beats(); n++) begin
      bit [3:0] lanes = axi4_lanes(beat_addr(n), size);
      beat_gap.push_back(($urandom_range(99) < 75) ? 0 : $urandom_range(3, 1));
      if (dir == AXI4_WRITE) begin
        data.push_back($urandom());
`ifdef TB_BUG_STRB
        strb.push_back(4'hF);                                   // VIP BUG: ignores byte lanes
`else
        strb.push_back(($urandom_range(99) < full_strb_pct) ? lanes : (lanes & 4'($urandom())));
`endif
      end
    end
  endfunction

  function string burst_name();
    case (burst) 2'b00: return "FIXED"; 2'b01: return "INCR"; 2'b10: return "WRAP"; default: return "RSVD"; endcase
  endfunction

  function string convert2string();
    string s = $sformatf("%s id=%h addr=%04h %s len=%0d size=%0dB",
                         dir == AXI4_WRITE ? "WR" : "RD", id, addr, burst_name(), beats(), 1 << size);
    if (reordered)   s = {s, " [reordered]"};
    if (interleaved) s = {s, " [interleaved]"};
    return s;
  endfunction

endclass : axi4_txn

// single write beat as it happens on the bus (feeds the memory model)
class axi4_wbeat extends uvm_object;
  `uvm_object_utils(axi4_wbeat)
  bit [15:0] addr;
  bit [31:0] data;
  bit [3:0]  strb;
  bit        ram;     // burst targets RAM (otherwise the slave must ignore it)
  realtime   t;
  function new(string name = "axi4_wbeat"); super.new(name); endfunction
endclass
