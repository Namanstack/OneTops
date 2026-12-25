`timescale 1ns/1ps
// =============================================================================
// pgv_reset_ctrl.v -- reset controller (v1.2 section 8)
// Status: COMPLETE v1 (tb/tb_reset_ctrl.v passes). Ports frozen.
//
// Assert immediately, release slowly and in order:
//   rst_por_n -> rst_aon_n -> rst_sys_n (stretch) -> 2-FF sync on clk_main
//
// Sources and what they reset:
//   rst_por_n pin             everything (async)
//   vok_crit = 0 (pin)        rst_aon_n + rst_sys_n at once (async); release only
//                             after the BOD has seen N_HOLD good cycles
//   wdt / pmu / sw request    rst_sys_n, stretched RST_STRETCH clk_aon cycles
//   lockout (from SYS)        holds rst_sys_n for as long as it is 1
//   test_mode                 vok_crit ignored, resets follow rst_por_n only
//
// rst_cause_set: 1-cycle pulses [WDT] [PMU] [SW] (all that are active are
// recorded, no priority needed). POR and CRIT are recorded by SYS itself.
//
// res_ready = rst_sys_n released AND clk_main seen running. clk_main is
// checked with a toggle round trip (clk_aon -> clk_main -> clk_aon); if
// no echo comes back for MAIN_DEAD clk_aon cycles, res_ready drops.
// =============================================================================
`include "pgv_defines.vh"
module pgv_reset_ctrl #(
    parameter RST_STRETCH = 16,               // clk_aon cycles (>=2)
    parameter MAIN_DEAD   = 16                // clk_aon cycles without clk_main echo
)(
    input  wire       clk_aon,
    input  wire       clk_main,
    input  wire       rst_por_n,              // pin, async
    input  wire       vok_crit,               // pin, async. 0 = critical
    input  wire       test_mode,
    input  wire       crit_ok_held,           // from BOD (rst_por_n domain)
    input  wire       wdt_rst_req,            // clk_aon, level or pulse
    input  wire       pmu_rst_req,
    input  wire       sw_rst_req,             // from SYS (key write)
    input  wire       lockout,                // from SYS: hold rst_sys_n

    output wire       rst_aon_n,              // AON blocks
    output wire       rst_sys_n,              // switchable region, sync to clk_main
    output wire       sys_rst_active,         // clk_aon view: 1 while system in reset
    output wire       res_ready,              // to PMU: system out of reset
    output reg  [4:0] rst_cause_set           // 1-cycle pulses to SYS RST_CAUSE
);
    // ---------- AON reset: POR or vok_crit, async assert ----------
    // test_mode: vok_crit bypassed, follow rst_por_n only
    wire aon_async_n = rst_por_n & (test_mode | vok_crit);

    reg [1:0] aon_rel;
    always @(posedge clk_aon or negedge aon_async_n) begin
        if (!aon_async_n) aon_rel <= 2'b00;
        else              aon_rel <= {aon_rel[0], (crit_ok_held | test_mode)};
    end
    assign rst_aon_n = test_mode ? rst_por_n : aon_rel[1];

    // ---------- System reset request (clk_aon) ----------
    wire sync_src = wdt_rst_req | pmu_rst_req | sw_rst_req | lockout;

    localparam CW = 8;
    localparam [CW-1:0] STRETCH = (RST_STRETCH < 2) ? 2 : RST_STRETCH;
    reg [CW-1:0] stretch;
    reg          sys_hold;     // 1 = keep rst_sys_n asserted
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            stretch  <= STRETCH;
            sys_hold <= 1'b1;
        end else if (sync_src) begin
            stretch  <= STRETCH;
            sys_hold <= 1'b1;
        end else if (stretch != 0) begin
            stretch  <= stretch - 1'b1;
        end else begin
            sys_hold <= 1'b0;
        end
    end
    assign sys_rst_active = sys_hold;

    // ---------- rst_sys_n: async assert, 2-FF release on clk_main ----------
    wire sys_async_n = test_mode ? rst_por_n : (rst_aon_n & ~sys_hold);
    reg [1:0] sys_rel;
    always @(posedge clk_main or negedge sys_async_n) begin
        if (!sys_async_n) sys_rel <= 2'b00;
        else              sys_rel <= {sys_rel[0], 1'b1};
    end
    assign rst_sys_n = sys_rel[1];

    // ---------- clk_main alive monitor (toggle round trip) ----------
    reg  ping;                                 // clk_aon: flips when the echo is back
    wire ping_m, echo_a;
    pgv_sync2 u_s_ping (.clk(clk_main), .rst_n(rst_aon_n), .d(ping),   .q(ping_m));
    pgv_sync2 u_s_echo (.clk(clk_aon),  .rst_n(rst_aon_n), .d(ping_m), .q(echo_a));

    localparam DW = 8;
    reg [DW-1:0] dead_cnt;
    reg          main_alive;
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            ping <= 1'b0; dead_cnt <= {DW{1'b0}}; main_alive <= 1'b0;
        end else if (echo_a == ping) begin        // clk_main answered
            ping <= ~ping; dead_cnt <= {DW{1'b0}}; main_alive <= 1'b1;
        end else if (dead_cnt >= MAIN_DEAD[DW-1:0]) begin
            main_alive <= 1'b0;
        end else begin
            dead_cnt <= dead_cnt + 1'b1;
        end
    end

    // res_ready: rst_sys_n seen released (in clk_aon) and clk_main running
    wire sys_out_a;
    pgv_sync2 u_s_rr (.clk(clk_aon), .rst_n(rst_aon_n), .d(rst_sys_n), .q(sys_out_a));
    assign res_ready = sys_out_a & main_alive;

    // ---------- Reset-cause pulses ----------
    // POR and CRIT are recorded by SYS from the raw pins (POR-only flops).
    // Rising-edge detect: a level request still gives exactly one pulse.
    reg [2:0] req_d;                           // {sw, pmu, wdt} last cycle
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            rst_cause_set <= 5'b0; req_d <= 3'b000;
        end else begin
            req_d                  <= {sw_rst_req, pmu_rst_req, wdt_rst_req};
            rst_cause_set          <= 5'b0;
            rst_cause_set[`RC_WDT] <= wdt_rst_req & ~req_d[0];
            rst_cause_set[`RC_PMU] <= pmu_rst_req & ~req_d[1];
            rst_cause_set[`RC_SW]  <= sw_rst_req  & ~req_d[2];
        end
    end
endmodule
