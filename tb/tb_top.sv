//=============================================================================
// tb_top.sv
//=============================================================================
`timescale 1ns/1ps

module tb_top;
  import uvm_pkg::*;
  import axi4_test_pkg::*;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  // reset: 5 clocks at power-on, plus any pulse a test requests (tb_reset_if)
  logic por_done = 1'b0;
  logic rst_n;
  tb_reset_if rst_ctrl (.aclk(clk));
  assign rst_n = por_done && !rst_ctrl.reset_req;
  initial begin
    repeat (5) @(posedge clk);
    por_done <= 1'b1;
  end

  axi4_if #(.ID_W(4), .ADDR_W(16), .DATA_W(32)) bus (.aclk(clk), .aresetn(rst_n));

`ifdef NO_INTERLEAVE
  localparam bit INTERLEAVE = 1'b0;
`else
  localparam bit INTERLEAVE = 1'b1;
`endif

  axi4_mem_slave #(.STALL_EN(1'b1), .INTERLEAVE_EN(INTERLEAVE), .MAX_OUT(4)) dut (
    .aclk(clk), .aresetn(rst_n),
    .awvalid(bus.awvalid), .awready(bus.awready), .awid(bus.awid), .awaddr(bus.awaddr),
    .awlen(bus.awlen), .awsize(bus.awsize), .awburst(bus.awburst), .awlock(bus.awlock),
    .awcache(bus.awcache), .awprot(bus.awprot), .awqos(bus.awqos),
    .wvalid(bus.wvalid), .wready(bus.wready), .wdata(bus.wdata), .wstrb(bus.wstrb), .wlast(bus.wlast),
    .bvalid(bus.bvalid), .bready(bus.bready), .bid(bus.bid), .bresp(bus.bresp),
    .arvalid(bus.arvalid), .arready(bus.arready), .arid(bus.arid), .araddr(bus.araddr),
    .arlen(bus.arlen), .arsize(bus.arsize), .arburst(bus.arburst), .arlock(bus.arlock),
    .arcache(bus.arcache), .arprot(bus.arprot), .arqos(bus.arqos),
    .rvalid(bus.rvalid), .rready(bus.rready), .rid(bus.rid), .rdata(bus.rdata),
    .rresp(bus.rresp), .rlast(bus.rlast)
  );

  // white-box probe for the optional exact read check (not part of the VIP)
  axi4_slave_probe_if probe (.aclk(clk), .aresetn(rst_n));
  assign probe.r_launch = dut.r_launch;

  initial begin
    uvm_config_db#(virtual axi4_if)::set(null, "uvm_test_top.env.agent.*", "vif", bus);
    uvm_config_db#(virtual axi4_slave_probe_if)::set(null, "uvm_test_top.env.probe_mon", "probe_vif", probe);
    uvm_config_db#(virtual tb_reset_if)::set(null, "uvm_test_top", "rst_ctrl", rst_ctrl);
    if ($test$plusargs("WAVES")) begin
      $dumpfile("waves.fst");
      $dumpvars(0, tb_top);
    end
    run_test();
  end
endmodule : tb_top

// NO_SVA builds the environment without the protocol checker, to show what
// the scoreboard alone catches (mutation ablation only)
`ifndef NO_SVA
bind axi4_mem_slave axi4_protocol_checker #(.ID_W(4), .ADDR_W(16), .DATA_W(32)) u_axi4_sva (.*);
`endif
