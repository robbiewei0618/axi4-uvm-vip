//=============================================================================
// axi4_vip_pkg.sv  -  reusable AXI4 master VIP
//=============================================================================
package axi4_vip_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  `include "axi4_txn.sv"
  `include "axi4_master_driver.sv"
  `include "axi4_monitor.sv"
  `include "axi4_coverage.sv"
  `include "axi4_handshake_coverage.sv"
  `include "axi4_agent.sv"
endpackage : axi4_vip_pkg
