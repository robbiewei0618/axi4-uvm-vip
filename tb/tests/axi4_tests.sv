//=============================================================================
// axi4_tests.sv
//
//   axi4_smoke_test         a few random bursts
//   axi4_directed_test      burst type / size / alignment / 4 KB / region corners
//   axi4_random_test        broad constrained-random mix (+NUM_TXNS=N)
//   axi4_long_test          long INCR bursts, 256 beats, 4 KB-edge endings
//   axi4_ooo_test           cross-ID reordering and same-ID ordering
//   axi4_race_test          concurrent reads/writes to the same bytes
//   axi4_backpressure_test  heavy B/R back-pressure: deep queues, long stalls
//   axi4_read_wait_test     read beats wait for RREADY while their word is written
//   axi4_reset_test         resets mid-run (bus idle, then bursts in flight)
//   axi4_full_test          all of the above in phases (coverage closure)
//=============================================================================
class axi4_base_test extends uvm_test;
  `uvm_component_utils(axi4_base_test)

  axi4_env     env;
  int unsigned num_txns = 0;
  virtual tb_reset_if rst_ctrl;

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
    if (!uvm_config_db#(virtual tb_reset_if)::get(this, "", "rst_ctrl", rst_ctrl))
      `uvm_fatal("NOVIF", "tb_reset_if not found in config_db")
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

  task run_read_wait(int unsigned rounds);
    axi4_read_wait_seq s = axi4_read_wait_seq::type_id::create("read_wait");
    s.rounds = rounds;
    s.start(env.agent.sqr);
  endtask

  // change the master's READY policy at run time (percent of clocks BREADY /
  // RREADY are high, and percent chance per clock to start a 4-24 clock stall)
  function void set_ready_policy(int unsigned bready_pct, int unsigned rready_pct, int unsigned stall_pct);
    env.agent.drv.bready_pct = bready_pct;
    env.agent.drv.rready_pct = rready_pct;
    env.agent.drv.stall_pct  = stall_pct;
  endfunction

  // pulse ARESETn while nothing is in flight (every sequence above has completed)
  task idle_reset(int unsigned cycles = 8);
    if (env.agent.drv.num_outstanding() != 0)
      `uvm_fatal("TEST", "idle_reset() called with transactions in flight")
    `uvm_info("TEST", $sformatf("pulsing ARESETn for %0d clocks (bus idle)", cycles), UVM_LOW)
    rst_ctrl.pulse(cycles);
    repeat (4) @(posedge rst_ctrl.aclk);
  endtask

  // run random traffic and pulse ARESETn after 'delay' clocks, with bursts in
  // flight; the driver aborts them, so the sequence still finishes
  task reset_during_traffic(int unsigned count, int unsigned delay, int unsigned cycles = 8);
    fork
      run_random(count, PROF_WINDOW);
      begin
        repeat (delay) @(posedge rst_ctrl.aclk);
        `uvm_info("TEST", $sformatf("pulsing ARESETn for %0d clocks with %0d bursts in flight", cycles,
                  env.agent.drv.num_outstanding()), UVM_LOW)
        rst_ctrl.pulse(cycles);
      end
    join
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

class axi4_read_wait_test extends axi4_base_test;
  `uvm_component_utils(axi4_read_wait_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure();
    uvm_config_db#(int unsigned)::set(this, "env.agent.drv", "rready_pct", 10);
  endfunction
  task run_body(); run_read_wait(n(300)); endtask
endclass

// Resets in the middle of a run. RAM keeps its contents through ARESETn (DUT
// spec), so after each reset the same 64-byte windows are read again and the
// scoreboard checks data written before the reset.
//   1. race traffic, then an idle reset (nothing in flight)
//   2. reset while bursts are in flight: the slave drops them; the driver
//      aborts them, the monitor drops its per-ID queues, the scoreboard keeps
//      the write beats that were accepted (the slave did write them)
//   3. race + random traffic again: queues, IDs and counters restarted cleanly
class axi4_reset_test extends axi4_base_test;
  `uvm_component_utils(axi4_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body();
    run_race(n(200));
    idle_reset();
    run_race(n(200));
    for (int k = 0; k < 4; k++)
      reset_during_traffic(.count(60), .delay(40 + 37 * k));
    run_race(n(200));
    run_random(n(200), PROF_RANDOM);
  endtask
endclass

// Coverage-closure run. Each phase has one job (see docs/vplan.md):
//   1 directed      every burst type / size / alignment / 4 KB / region corner
//   2 random        broad mix incl. every AxCACHE code, ROM and unmapped
//   3 long          INCR up to 256 beats and 4 KB-edge endings
//   4 ooo + short   cross-ID reordering, same-ID order, many IDs interleaving
//   5 race          reads and writes racing on 64-byte windows
//   6 backpressure  BREADY/RREADY mostly low: 5 reads / 6-8 writes in flight,
//                   R and B stalls of 17+ clocks
//   7 read wait     R beats waiting for RREADY while their word is written
//   8 resets        ARESETn with the bus idle and with bursts in flight; data
//                   written before a reset is read after it
class axi4_full_test extends axi4_base_test;
  `uvm_component_utils(axi4_full_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_body();
    announce_phase(1, "directed corners");
    run_directed();
    announce_phase(2, "random mix");
    run_random(n(2000), PROF_RANDOM);
    announce_phase(3, "long bursts");
    run_random(200, PROF_LONG);
    announce_phase(4, "out of order");
    run_ooo(40);
    run_random(500, PROF_SHORT);
    announce_phase(5, "read/write race");
    run_race(600);
    announce_phase(6, "back-pressure");
    set_ready_policy(.bready_pct(20), .rready_pct(20), .stall_pct(6));
    run_random(500, PROF_SHORT);
    announce_phase(7, "read beats waiting for RREADY");
    set_ready_policy(.bready_pct(70), .rready_pct(10), .stall_pct(3));
    run_read_wait(100);
    announce_phase(8, "resets mid-run");
    set_ready_policy(.bready_pct(70), .rready_pct(70), .stall_pct(3));
    idle_reset();
    reset_during_traffic(.count(60), .delay(50));
    run_race(200);
  endtask

  function void announce_phase(int unsigned number, string what);
    `uvm_info("PHASE", $sformatf("phase %0d: %s", number, what), UVM_LOW)
  endfunction
endclass
