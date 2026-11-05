//=============================================================================
// axi4_env.sv
//=============================================================================
class axi4_env extends uvm_env;
  `uvm_component_utils(axi4_env)

  axi4_agent          agent;
  axi4_mem_scoreboard sb;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    agent = axi4_agent         ::type_id::create("agent", this);
    sb    = axi4_mem_scoreboard::type_id::create("sb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.txn_export);
    agent.mon.wbeat_ap.connect(sb.wbeat_export);
  endfunction
endclass : axi4_env
