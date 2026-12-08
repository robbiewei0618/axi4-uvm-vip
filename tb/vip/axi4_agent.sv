//=============================================================================
// axi4_agent.sv  -  master agent (active) or monitor-only (passive)
//=============================================================================
typedef uvm_sequencer #(axi4_txn) axi4_sequencer;

class axi4_agent extends uvm_agent;
  `uvm_component_utils(axi4_agent)

  axi4_sequencer          sqr;
  axi4_master_driver      drv;
  axi4_monitor            mon;
  axi4_coverage           cov;      // burst-level functional coverage
  axi4_handshake_coverage hs_cov;   // per-clock VALID/READY coverage

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon    = axi4_monitor           ::type_id::create("mon", this);
    cov    = axi4_coverage          ::type_id::create("cov", this);
    hs_cov = axi4_handshake_coverage::type_id::create("hs_cov", this);
    if (get_is_active() == UVM_ACTIVE) begin
      sqr = axi4_sequencer    ::type_id::create("sqr", this);
      drv = axi4_master_driver::type_id::create("drv", this);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    mon.ap.connect(cov.analysis_export);
    if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass : axi4_agent
