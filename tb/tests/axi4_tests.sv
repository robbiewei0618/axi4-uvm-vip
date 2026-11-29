//=============================================================================
// axi4_tests.sv
//
//   axi4_smoke_test         a few random bursts
//   axi4_directed_test      burst type / size / alignment / 4 KB / region corners
//   axi4_random_test        broad constrained-random mix (+NUM_TXNS=N)
//   axi4_long_test          long INCR bursts, 256 beats, 4 KB-edge endings
//   axi4_ooo_test           cross-ID reordering and same-ID ordering
//   axi4_race_test          concurrent reads/writes to the same bytes
//   axi4_backpressure_test  heavy B/R back-pressure and a single-outstanding master
//   axi4_full_test          all of the above (coverage closure)
//   axi4_knob_test          every distribution set by +K_* knobs (ml/ coverage study)
//=============================================================================
class axi4_base_test extends uvm_test;
  `uvm_component_utils(axi4_base_test)

  axi4_env     env;
  int unsigned num_txns = 0;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void configure();
  endfunction

  function void build_phase(uvm_phase phase);
    string verb;
    super.build_phase(phase);
    configure();
    env = axi4_env::type_id::create("env", this);
    void'($value$plusargs("NUM_TXNS=%d", num_txns));
    if ($value$plusargs("VERBOSITY=%s", verb)) begin
      uvm_verbosity v = UVM_MEDIUM;
      case (verb)
        "NONE": v = UVM_NONE; "LOW": v = UVM_LOW; "MEDIUM": v = UVM_MEDIUM;
        "HIGH": v = UVM_HIGH; "FULL": v = UVM_FULL; "DEBUG": v = UVM_DEBUG;
        default: `uvm_warning("TEST", {"unknown +VERBOSITY=", verb})
      endcase
      uvm_root::get().set_report_verbosity_level_hier(v);
    end
    uvm_report_server::get_server().set_max_quit_count(25);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    #200ns;
    run_body();
    #500ns;
    phase.drop_objection(this);
  endtask

  virtual task run_body();
  endtask

  function int unsigned n(int unsigned dflt);
    return (num_txns != 0) ? num_txns : dflt;
  endfunction

  task run_random(int unsigned count, axi4_profile_e prof, int unsigned wpct = 50);
    axi4_random_seq s = axi4_random_seq::type_id::create("rand");
    s.num_txns = count; s.profile = prof; s.write_pct = wpct;
    s.start(env.agent.sqr);
  endtask

  task run_directed();
    axi4_directed_seq s = axi4_directed_seq::type_id::create("directed");
    s.start(env.agent.sqr);
  endtask

  task run_ooo(int unsigned rounds);
    axi4_ooo_seq s = axi4_ooo_seq::type_id::create("ooo");
    s.rounds = rounds;
    s.start(env.agent.sqr);
  endtask

  task run_race(int unsigned count);
    axi4_race_seq s = axi4_race_seq::type_id::create("race");
    s.num_txns = count;
    s.start(env.agent.sqr);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n_err = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n_err == 0) `uvm_info("RESULT", "*** TEST PASSED ***", UVM_NONE)
    else            `uvm_info("RESULT", $sformatf("*** TEST FAILED (%0d errors) ***", n_err), UVM_NONE)
  endfunction
endclass : axi4_base_test

class axi4_smoke_test extends axi4_base_test;
  `uvm_component_utils(axi4_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body(); run_random(n(30), PROF_RANDOM); endtask
endclass

class axi4_directed_test extends axi4_base_test;
  `uvm_component_utils(axi4_directed_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body(); run_directed(); endtask
endclass

class axi4_random_test extends axi4_base_test;
  `uvm_component_utils(axi4_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body(); run_random(n(1500), PROF_RANDOM); endtask
endclass

class axi4_long_test extends axi4_base_test;
  `uvm_component_utils(axi4_long_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body(); run_random(n(150), PROF_LONG); endtask
endclass

class axi4_ooo_test extends axi4_base_test;
  `uvm_component_utils(axi4_ooo_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body();
    run_ooo(n(40));
    run_random(n(400), PROF_SHORT);
  endtask
endclass

class axi4_race_test extends axi4_base_test;
  `uvm_component_utils(axi4_race_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body(); run_race(n(600)); endtask
endclass

class axi4_backpressure_test extends axi4_base_test;
  `uvm_component_utils(axi4_backpressure_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure();
    uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "bready_pct", 20);
    uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "rready_pct", 20);
    uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "stall_pct", 6);
  endfunction
  task run_body(); run_random(n(500), PROF_SHORT); endtask
endclass

class axi4_full_test extends axi4_base_test;
  `uvm_component_utils(axi4_full_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body();
    run_directed();
    run_random(n(2000), PROF_RANDOM);
    run_random(200, PROF_LONG);
    run_ooo(40);
    run_random(500, PROF_SHORT);
    run_race(600);
  endtask
endclass

// knob-driven test for the coverage-closure experiments (ml/):
//   +K_REGION=.. +K_BURST=.. +K_SIZE=.. +K_LEN=.. +K_EDGE4K=.. +K_WINDOW=..
//   +K_IDMAX=.. +K_WRITE=..                       stimulus knobs (axi4_knobs)
//   +K_BREADY=.. +K_RREADY=.. +K_STALL=.. +K_MAXOUT=..   driver back-pressure
class axi4_knob_test extends axi4_base_test;
  `uvm_component_utils(axi4_knob_test)
  axi4_knobs            knobs;
  axi4_closure_coverage closure_cov;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    closure_cov = axi4_closure_coverage::type_id::create("closure_cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.agent.mon.ap.connect(closure_cov.analysis_export);
  endfunction

  function void configure();
    int unsigned value;
    knobs = axi4_knobs::type_id::create("knobs");
    knobs.from_plusargs();
    if ($value$plusargs("K_BREADY=%d", value)) uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "bready_pct", value);
    if ($value$plusargs("K_RREADY=%d", value)) uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "rready_pct", value);
    if ($value$plusargs("K_STALL=%d",  value)) uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "stall_pct", value);
    if ($value$plusargs("K_MAXOUT=%d", value)) uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "max_outstanding", value);
  endfunction

  task run_body();
    axi4_knob_seq s = axi4_knob_seq::type_id::create("knob");
    s.knobs    = knobs;
    s.num_txns = n(30);
    s.start(env.agent.sqr);
  endtask
endclass
