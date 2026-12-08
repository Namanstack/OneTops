`timescale 1ns/1ps
// =============================================================================
// pgv_wake_timer.v -- shared prescaler + one-shot wake timer (v1.2 section 7)
// Owner: Kartik / Bharat.   Status: STUB (ports frozen)
//
// The stub never fires a wake event but does produce a tick (prescaler /1).
//
// TODO(owner):
//   [ ] 8-bit prescaler (div 1..256) -> tick, also feeds the WDT
//   [ ] PGV_TMR_W-bit one-shot counter, restarts on wt_restart
//   [ ] At WT_PERIOD: wake_evt pulse + WT_STATUS.EXPIRED sticky
//   [ ] WT_CTRL.EN, WT_PERIOD saturates on write (no mask)
//   [ ] tb/tb_wake_timer.v
// =============================================================================
`include "pgv_defines.vh"
module pgv_wake_timer (
    input  wire        clk_aon,
    input  wire        rst_aon_n,

    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    input  wire        wt_restart,     // from PMU, pulse
    output wire        wake_evt,       // to PMU, pulse
    output wire        tick            // prescaled tick, to WDT
);
    // ----------------------- STUB BODY -----------------------
    assign prdata   = 32'h0;
    assign pready   = 1'b1;
    assign pslverr  = 1'b0;
    assign wake_evt = 1'b0;
    assign tick     = 1'b1;
endmodule
