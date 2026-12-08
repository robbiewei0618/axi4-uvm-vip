//=============================================================================
// axi4_slave_probe_monitor.sv  -  white-box: when did the slave sample memory?
//
// Publishes one item per R beat the slave launches, numbered in launch order.
// The slave has a single R output register, so the k-th launch is the k-th
// R beat on the bus; the scoreboard pairs them with the monitor's global
// R-beat index (axi4_txn::r_beat_index). Both counts restart at reset.
// Only the TIME comes from the DUT: the expected address and data are
// computed by the testbench's own models (axi4_beat_addr + write history).
//=============================================================================
class axi4_read_launch extends uvm_object;
  `uvm_object_utils(axi4_read_launch)
  int unsigned index;   // launch number = R-beat number on the bus
  realtime     t;       // the clock on which memory was read
  realtime     period;  // ACLK period, measured
  function new(string name = "axi4_read_launch"); super.new(name); endfunction
endclass

class axi4_slave_probe_monitor extends uvm_component;
  `uvm_component_utils(axi4_slave_probe_monitor)

  virtual axi4_slave_probe_if        vif;
  uvm_analysis_port #(axi4_read_launch) launch_ap;
  int unsigned n_launches;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    launch_ap = new("launch_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual axi4_slave_probe_if)::get(this, "", "probe_vif", vif))
      `uvm_fatal("NOVIF", "axi4_slave_probe_if not found in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    realtime last_edge, period;
    @(posedge vif.aresetn);
    forever begin
      @(vif.cb);
      if (last_edge != 0) period = $realtime - last_edge;
      last_edge = $realtime;
      if (!vif.cb.aresetn) begin
        n_launches = 0;                       // the monitor restarts its R-beat count too
        continue;
      end
      if (vif.cb.r_launch) begin
        axi4_read_launch l = axi4_read_launch::type_id::create("launch");
        l.index  = n_launches++;
        l.t      = $realtime;
        l.period = period;
        launch_ap.write(l);
      end
    end
  endtask
endclass : axi4_slave_probe_monitor
