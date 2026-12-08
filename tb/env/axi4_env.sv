//=============================================================================
// axi4_env.sv
//
// agent (black-box VIP) + memory scoreboard. If tb_top provides the slave
// probe, a probe monitor is added and the scoreboard's white-box read check
// is switched on; +NO_WHITEBOX keeps the environment purely black-box.
//=============================================================================
class axi4_env extends uvm_env;
  `uvm_component_utils(axi4_env)

  axi4_agent               agent;
  axi4_mem_scoreboard      sb;
  axi4_slave_probe_monitor probe_mon;     // null when white-box checking is off

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    virtual axi4_slave_probe_if probe_vif;
    super.build_phase(phase);
    agent = axi4_agent         ::type_id::create("agent", this);
    sb    = axi4_mem_scoreboard::type_id::create("sb", this);
    if (uvm_config_db#(virtual axi4_slave_probe_if)::get(this, "probe_mon", "probe_vif", probe_vif) &&
        !$test$plusargs("NO_WHITEBOX")) begin
      probe_mon      = axi4_slave_probe_monitor::type_id::create("probe_mon", this);
      sb.whitebox_en = 1;
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.txn_export);
    agent.mon.wbeat_ap.connect(sb.wbeat_export);
    agent.mon.reset_ap.connect(sb.reset_export);
    if (probe_mon != null) probe_mon.launch_ap.connect(sb.launch_export);
  endfunction
endclass : axi4_env
