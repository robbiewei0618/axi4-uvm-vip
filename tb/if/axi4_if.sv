//=============================================================================
// axi4_if.sv  -  AXI4 interface with master-driver and monitor clocking blocks
//=============================================================================
interface axi4_if #(
  parameter int ID_W   = 4,
  parameter int ADDR_W = 16,
  parameter int DATA_W = 32
)(
  input logic aclk,
  input logic aresetn
);
  localparam int STRB_W = DATA_W / 8;

  logic              awvalid, awready;
  logic [ID_W-1:0]   awid;
  logic [ADDR_W-1:0] awaddr;
  logic [7:0]        awlen;
  logic [2:0]        awsize;
  logic [1:0]        awburst;
  logic              awlock;
  logic [3:0]        awcache;
  logic [2:0]        awprot;
  logic [3:0]        awqos;

  logic              wvalid, wready;
  logic [DATA_W-1:0] wdata;
  logic [STRB_W-1:0] wstrb;
  logic              wlast;

  logic              bvalid, bready;
  logic [ID_W-1:0]   bid;
  logic [1:0]        bresp;

  logic              arvalid, arready;
  logic [ID_W-1:0]   arid;
  logic [ADDR_W-1:0] araddr;
  logic [7:0]        arlen;
  logic [2:0]        arsize;
  logic [1:0]        arburst;
  logic              arlock;
  logic [3:0]        arcache;
  logic [2:0]        arprot;
  logic [3:0]        arqos;

  logic              rvalid, rready;
  logic [ID_W-1:0]   rid;
  logic [DATA_W-1:0] rdata;
  logic [1:0]        rresp;
  logic              rlast;

  clocking drv_cb @(posedge aclk);
    default input #1step output #1;
    output awvalid, awid, awaddr, awlen, awsize, awburst, awlock, awcache, awprot, awqos;
    output wvalid, wdata, wstrb, wlast;
    output bready;
    output arvalid, arid, araddr, arlen, arsize, arburst, arlock, arcache, arprot, arqos;
    output rready;
    input  awready, wready, bvalid, bid, bresp, arready, rvalid, rid, rdata, rresp, rlast;
  endclocking

  clocking mon_cb @(posedge aclk);
    default input #1step;
    input aresetn;
    input awvalid, awready, awid, awaddr, awlen, awsize, awburst, awlock, awcache, awprot, awqos;
    input wvalid, wready, wdata, wstrb, wlast;
    input bvalid, bready, bid, bresp;
    input arvalid, arready, arid, araddr, arlen, arsize, arburst, arlock, arcache, arprot, arqos;
    input rvalid, rready, rid, rdata, rresp, rlast;
  endclocking

  task automatic drive_idle();
    awvalid = 0; awid = '0; awaddr = '0; awlen = '0; awsize = '0; awburst = '0;
    awlock = 0; awcache = '0; awprot = '0; awqos = '0;
    wvalid = 0; wdata = '0; wstrb = '0; wlast = 0;
    bready = 0;
    arvalid = 0; arid = '0; araddr = '0; arlen = '0; arsize = '0; arburst = '0;
    arlock = 0; arcache = '0; arprot = '0; arqos = '0;
    rready = 0;
  endtask
endinterface : axi4_if
