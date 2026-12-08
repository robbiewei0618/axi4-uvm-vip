//=============================================================================
// axi4_handshake_coverage.sv  -  VALID/READY handshake coverage, per channel
//
// Sampled on every ACLK edge outside reset (monitor clocking block), for
// AW, W, B, AR and R independently:
//   state      VALID/READY on this clock: idle, READY first, VALID waiting,
//              handshake
//   hs_kind    how a handshake was reached
//                same_clock    VALID and READY both rose on this clock
//                ready_first   READY was already waiting for VALID
//                after_stall   VALID was waiting for READY (stall recovery)
//                back_to_back  there was a handshake on the previous clock too
//   stall_len  clocks VALID waited for READY before its handshake:
//              1, 2-4, 5-8, 9-16, 17+
// and one cross-channel group: how many channels hand shake on the same clock
// (1..5) and the pairs that matter: AW+W, W+B, AR+R, W+R, AW+AR.
//
// Not binned because AXI forbids it (A3.2.1): VALID dropping before its
// handshake. The SVA checker asserts that (M1-M3, S1-S2) instead.
// Counters mirror the bins so the log shows the hit counts per channel.
//=============================================================================
typedef enum int { HS_SAME_CLOCK, HS_READY_FIRST, HS_AFTER_STALL, HS_BACK_TO_BACK } axi4_hs_kind_e;

class axi4_channel_hs_cov;
  string name;

  // previous clock
  local bit          valid_q, ready_q;
  local int unsigned stall;           // clocks VALID has waited so far

  // sampled values
  bit [1:0]      vr;                  // {VALID, READY}
  axi4_hs_kind_e kind;
  int unsigned   stall_len;

  // hit counters (mirror the bins)
  int unsigned n_state[4];
  int unsigned n_kind[4];
  int unsigned n_stall[5];
  int unsigned max_stall;

  covergroup cg_state;
    option.per_instance = 1;
    cp_vr: coverpoint vr {
      bins idle = {2'b00}; bins ready_first = {2'b01}; bins valid_wait = {2'b10}; bins handshake = {2'b11};
    }
  endgroup

  covergroup cg_hs_kind;
    option.per_instance = 1;
    cp_kind: coverpoint kind {
      bins same_clock   = {HS_SAME_CLOCK};
      bins ready_first  = {HS_READY_FIRST};
      bins after_stall  = {HS_AFTER_STALL};
      bins back_to_back = {HS_BACK_TO_BACK};
    }
  endgroup

  covergroup cg_stall;
    option.per_instance = 1;
    cp_len: coverpoint stall_len {
      bins c1 = {1}; bins c2_4 = {[2:4]}; bins c5_8 = {[5:8]}; bins c9_16 = {[9:16]}; bins c17_up = {[17:$]};
    }
  endgroup

  function new(string name);
    this.name  = name;
    cg_state   = new();
    cg_hs_kind = new();
    cg_stall   = new();
  endfunction

  function void reset();
    valid_q = 0; ready_q = 0; stall = 0;
  endfunction

  // call once per clock; returns 1 on a handshake
  function bit sample(bit valid, bit ready);
    bit hs = valid && ready;
    vr = {valid, ready};
    n_state[vr]++;
    cg_state.sample();
    if (hs) begin
      if (valid_q && ready_q)       kind = HS_BACK_TO_BACK;
      else if (valid_q)             kind = HS_AFTER_STALL;
      else if (ready_q)             kind = HS_READY_FIRST;
      else                          kind = HS_SAME_CLOCK;
      n_kind[kind]++;
      cg_hs_kind.sample();
      if (stall != 0) begin
        stall_len = stall;
        n_stall[stall == 1 ? 0 : stall <= 4 ? 1 : stall <= 8 ? 2 : stall <= 16 ? 3 : 4]++;
        if (stall > max_stall) max_stall = stall;
        cg_stall.sample();
      end
      stall = 0;
    end else begin
      stall = valid ? stall + 1 : 0;
    end
    valid_q = valid;
    ready_q = ready;
    return hs;
  endfunction

  function real coverage();
    return (cg_state.get_inst_coverage() + cg_hs_kind.get_inst_coverage() + cg_stall.get_inst_coverage()) / 3.0;
  endfunction

  function string report();
    return $sformatf({"%-2s %5.1f%% | idle %0d, ready-first %0d, valid-wait %0d, handshake %0d | ",
                      "same-clock %0d, ready-first %0d, after-stall %0d, back-to-back %0d | ",
                      "stall 1:%0d 2-4:%0d 5-8:%0d 9-16:%0d 17+:%0d (max %0d)"},
                     name, coverage(), n_state[0], n_state[1], n_state[2], n_state[3],
                     n_kind[0], n_kind[1], n_kind[2], n_kind[3],
                     n_stall[0], n_stall[1], n_stall[2], n_stall[3], n_stall[4], max_stall);
  endfunction
endclass : axi4_channel_hs_cov

class axi4_handshake_coverage extends uvm_component;
  `uvm_component_utils(axi4_handshake_coverage)

  virtual axi4_if     vif;
  axi4_channel_hs_cov aw, w, b, ar, r;

  // cross-channel: handshakes on the same clock
  int unsigned n_hs;
  bit          aw_w, w_b, ar_r, w_r, aw_ar;
  int unsigned n_count[6];
  int unsigned n_pair[5];

  covergroup cg_multi;
    option.per_instance = 1;
    cp_count: coverpoint n_hs { bins one = {1}; bins two = {2}; bins three = {3}; bins four = {4}; bins five = {5}; }
    cp_aw_w:  coverpoint aw_w  { bins yes = {1}; }   // write address and data together
    cp_w_b:   coverpoint w_b   { bins yes = {1}; }   // write data while a response returns
    cp_ar_r:  coverpoint ar_r  { bins yes = {1}; }   // new read while read data returns
    cp_w_r:   coverpoint w_r   { bins yes = {1}; }   // write data and read data on one clock
    cp_aw_ar: coverpoint aw_ar { bins yes = {1}; }   // both address channels
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    aw = new("AW"); w = new("W"); b = new("B"); ar = new("AR"); r = new("R");
    cg_multi = new();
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
      if (!vif.mon_cb.aresetn) begin
        aw.reset(); w.reset(); b.reset(); ar.reset(); r.reset();
        continue;
      end
      sample();
    end
  endtask

  local function void sample();
    bit hs_aw = aw.sample(vif.mon_cb.awvalid, vif.mon_cb.awready);
    bit hs_w  = w .sample(vif.mon_cb.wvalid,  vif.mon_cb.wready);
    bit hs_b  = b .sample(vif.mon_cb.bvalid,  vif.mon_cb.bready);
    bit hs_ar = ar.sample(vif.mon_cb.arvalid, vif.mon_cb.arready);
    bit hs_r  = r .sample(vif.mon_cb.rvalid,  vif.mon_cb.rready);
    n_hs  = hs_aw + hs_w + hs_b + hs_ar + hs_r;
    aw_w  = hs_aw && hs_w;
    w_b   = hs_w  && hs_b;
    ar_r  = hs_ar && hs_r;
    w_r   = hs_w  && hs_r;
    aw_ar = hs_aw && hs_ar;
    n_count[n_hs]++;
    n_pair[0] += aw_w; n_pair[1] += w_b; n_pair[2] += ar_r; n_pair[3] += w_r; n_pair[4] += aw_ar;
    cg_multi.sample();
  endfunction

  function real coverage();
    return (aw.coverage() + w.coverage() + b.coverage() + ar.coverage() + r.coverage() +
            cg_multi.get_inst_coverage()) / 6.0;
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("AXI4 handshake coverage: %0.2f%%", coverage()), UVM_LOW)
    `uvm_info("HS_COV", aw.report(), UVM_LOW)
    `uvm_info("HS_COV", w.report(),  UVM_LOW)
    `uvm_info("HS_COV", b.report(),  UVM_LOW)
    `uvm_info("HS_COV", ar.report(), UVM_LOW)
    `uvm_info("HS_COV", r.report(),  UVM_LOW)
    `uvm_info("HS_COV", $sformatf({"same clock %5.1f%% | 1 ch %0d, 2 ch %0d, 3 ch %0d, 4 ch %0d, 5 ch %0d | ",
              "AW+W %0d, W+B %0d, AR+R %0d, W+R %0d, AW+AR %0d"},
              cg_multi.get_inst_coverage(), n_count[1], n_count[2], n_count[3], n_count[4], n_count[5],
              n_pair[0], n_pair[1], n_pair[2], n_pair[3], n_pair[4]), UVM_LOW)
  endfunction
endclass : axi4_handshake_coverage
