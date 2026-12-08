//=============================================================================
// axi4_slave_probe_if.sv  -  testbench-only white-box probe of axi4_mem_slave
//
// NOT part of the VIP: the VIP stays black-box. This interface exposes the
// one internal event the optional white-box read check needs:
//   r_launch : on this clock the slave reads memory into its R output
//              register for the next R beat (rtl/axi4_mem_slave.sv, r_launch)
// tb_top connects it with a hierarchical reference.
//=============================================================================
interface axi4_slave_probe_if (input logic aclk, input logic aresetn);
  logic r_launch;

  clocking cb @(posedge aclk);
    default input #1step;
    input aresetn, r_launch;
  endclocking
endinterface : axi4_slave_probe_if

//=============================================================================
// tb_reset_if  -  lets a test pulse the system reset in the middle of a run
//=============================================================================
interface tb_reset_if (input logic aclk);
  logic reset_req = 1'b0;

  // assert reset for 'cycles' clocks; changes right after a rising edge, so
  // de-assertion is synchronous to ACLK as AXI requires (A3.1.2)
  task automatic pulse(int unsigned cycles);
    @(posedge aclk);
    reset_req <= 1'b1;
    repeat (cycles) @(posedge aclk);
    reset_req <= 1'b0;
  endtask
endinterface : tb_reset_if
