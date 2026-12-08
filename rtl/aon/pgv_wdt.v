`timescale 1ns/1ps
// =============================================================================
// pgv_wdt.v -- Windowed watchdog, 3 stages (v1.2 section 6)
// Owner: Kartik.   Status: STUB (ports frozen, body to be written)
//
// The stub never escalates and always grants sleep_ack.
//
// TODO(owner):
//   [ ] Runs from reset, cannot be disabled, never pauses
//   [ ] Valid kick = PGV_WDT_KICK_KEY written while WIN_OPEN <= cnt < T_KICK
//   [ ] Stage 1 (T_KICK or bad kick) -> S1 flag, start T_S2
//   [ ] Stage 2 -> wdt_wake_req, start T_S3
//   [ ] Stage 3 (T_S3 or core_fault) -> wdt_rst_req
//   [ ] Modes: active / sleep-supervisor (timeout -> stage 2) / wake-grace
//   [ ] sleep_ack only in stage 0
//   [ ] Registers saturate on write. WDT_KICK never locked
//   [ ] tb/tb_wdt.v with PASS/FAIL
// =============================================================================
`include "pgv_defines.vh"
module pgv_wdt (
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

    input  wire        tick,           // prescaled tick from wake timer
    input  wire        sleep_req,      // from PMU
    input  wire [1:0]  sleep_class,
    output wire        sleep_ack,
    input  wire        wake_start,     // from PMU, pulse
    input  wire        core_fault,     // synced

    output wire        wdt_wake_req,   // stage 2 -> PMU
    output wire        wdt_rst_req,    // stage 3 -> reset controller
    output wire [1:0]  wdt_stage
);
    // ----------------------- STUB BODY -----------------------
    assign prdata       = 32'h0;
    assign pready       = 1'b1;
    assign pslverr      = 1'b0;
    assign sleep_ack    = sleep_req;
    assign wdt_wake_req = 1'b0;
    assign wdt_rst_req  = 1'b0;
    assign wdt_stage    = 2'd0;
endmodule
