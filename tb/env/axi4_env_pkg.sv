//=============================================================================
// axi4_env_pkg.sv
//=============================================================================
package axi4_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import axi4_vip_pkg::*;

  `include "axi4_slave_probe_monitor.sv"
  `include "axi4_mem_scoreboard.sv"
  `include "axi4_env.sv"
endpackage : axi4_env_pkg
