//=============================================================================
// axi4_pkg.sv  -  bus parameters, encodings and memory map
//=============================================================================
package axi4_pkg;
  /* verilator lint_off UNUSEDPARAM */   // full encoding tables, not all used by the RTL

  localparam int ID_W   = 4;
  localparam int ADDR_W = 16;
  localparam int DATA_W = 32;
  localparam int STRB_W = DATA_W / 8;

  // AxBURST
  localparam logic [1:0] BURST_FIXED = 2'b00;
  localparam logic [1:0] BURST_INCR  = 2'b01;
  localparam logic [1:0] BURST_WRAP  = 2'b10;

  // xRESP
  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_EXOKAY = 2'b01;
  localparam logic [1:0] RESP_SLVERR = 2'b10;
  localparam logic [1:0] RESP_DECERR = 2'b11;

  // Memory map (4 KB aligned regions, so a legal burst never spans two)
  //   0x0000 - 0x9FFF  RAM   read/write
  //   0xA000 - 0xAFFF  ROM   read: fixed pattern, write: SLVERR (ignored)
  //   0xB000 - 0xFFFF  none  DECERR
  localparam logic [ADDR_W-1:0] RAM_END = 16'hA000;
  localparam logic [ADDR_W-1:0] ROM_END = 16'hB000;

  /* verilator lint_on UNUSEDPARAM */
endpackage : axi4_pkg
