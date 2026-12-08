`timescale 1ns/1ps
// =============================================================================
// pgv_apb_bridge.v -- core (clk_per) -> AON APB (clk_aon) bridge (v1.2 s.3)
// Owner: Sanskriti.   Status: STUB (ports frozen)
//
// The stub answers every core access after 1 cycle with rdata = 0 and
// never drives the APB. AON registers are NOT reachable until this is done.
//
// TODO(owner): request/acknowledge TOGGLE handshake:
//   [ ] Core side: latch addr[11:0], wdata, we; flip req_tgl; hold core (ready=0)
//   [ ] req_tgl -> 2-FF sync -> AON side; holding regs stay stable meanwhile
//   [ ] AON side: one APB transfer (PSEL, then PENABLE, wait PREADY),
//       latch PRDATA + PSLVERR, flip ack_tgl
//   [ ] ack_tgl -> 2-FF sync -> core side: ready=1, rdata, err
//   [ ] Sub-word or misaligned: do not forward, err=1, flag SUBWORD
//   [ ] APB_TIMEOUT counter on core side -> err=1, flag TIMEOUT, save address
//   [ ] tb/tb_apb_bridge.v at clk_aon:clk_main = 1:1, 1:7, 1:1000
// =============================================================================
`include "pgv_defines.vh"
module pgv_apb_bridge (
    // Core side (clk_per, rst_sys_n) -- DBUS slave protocol (see pgv_bus.v)
    input  wire        clk_per,
    input  wire        rst_sys_n,
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  be,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output wire [31:0] rdata,
    output wire        err,
    output wire [2:0]  err_flags,      // sticky: [0] SUBWORD [1] BAD_ADDR [2] TIMEOUT

    // AON side (clk_aon, rst_aon_n) -- APB master
    input  wire        clk_aon,
    input  wire        rst_aon_n,
    output wire        psel,
    output wire        penable,
    output wire        pwrite,
    output wire [11:0] paddr,
    output wire [31:0] pwdata,
    input  wire [31:0] prdata,
    input  wire        pready,
    input  wire        pslverr
);
    // ----------------------- STUB BODY -----------------------
    always @(posedge clk_per or negedge rst_sys_n)
        if (!rst_sys_n) ready <= 1'b0;
        else            ready <= req & ~ready;
    assign rdata     = 32'h0;
    assign err       = 1'b0;
    assign err_flags = 3'b000;
    assign psel      = 1'b0;
    assign penable   = 1'b0;
    assign pwrite    = 1'b0;
    assign paddr     = 12'h0;
    assign pwdata    = 32'h0;
endmodule
