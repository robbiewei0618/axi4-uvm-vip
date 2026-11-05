//=============================================================================
// tb_top.sv
//=============================================================================
`timescale 1ns/1ps

module tb_top;
  import uvm_pkg::*;
  import axi4_test_pkg::*;

  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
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

  initial begin
    uvm_config_db#(virtual axi4_if)::set(null, "uvm_test_top.env.agent.*", "vif", bus);
    if ($test$plusargs("WAVES")) begin
      $dumpfile("waves.fst");
      $dumpvars(0, tb_top);
    end
    run_test();
  end
endmodule : tb_top

bind axi4_mem_slave axi4_protocol_checker #(.ID_W(4), .ADDR_W(16), .DATA_W(32)) u_axi4_sva (.*);
