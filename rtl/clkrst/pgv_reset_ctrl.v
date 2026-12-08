`timescale 1ns/1ps
// =============================================================================
// pgv_reset_ctrl.v -- reset controller (v1.2 section 8)
// Owner: Kartik.   Status: STARTER (works for the smoke test; owner finishes)
//
// Assert immediately, release slowly and in order:
//   rst_por_n -> rst_aon_n -> rst_sys_n (stretch) -> 2-FF sync on clk_main
//
// TODO(owner):
//   [ ] Priority + per-source rst_cause_set pulses for PMU and SW (done: POR, CRIT, WDT)
//   [ ] res_ready: also require clk_main seen toggling (edge monitor on clk_aon)
//   [ ] Testbench: every source, stretch length, lockout hold, test_mode bypass
// =============================================================================
`include "pgv_defines.vh"
module pgv_reset_ctrl #(
    parameter RST_STRETCH = 16                // clk_aon cycles (>=2)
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
    reg [CW-1:0] stretch;
    reg          sys_hold;     // 1 = keep rst_sys_n asserted
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            stretch  <= RST_STRETCH[CW-1:0];
            sys_hold <= 1'b1;
        end else if (sync_src) begin
            stretch  <= RST_STRETCH[CW-1:0];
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

    // res_ready: rst_sys_n seen released, back in clk_aon
    pgv_sync2 u_s_rr (.clk(clk_aon), .rst_n(rst_aon_n), .d(rst_sys_n), .q(res_ready));

    // ---------- Reset-cause pulses ----------
    // POR and CRIT are recorded by SYS from the raw pins (POR-only flops).
    // Here: synchronous sources only.
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) rst_cause_set <= 5'b0;
        else begin
            rst_cause_set <= 5'b0;
            rst_cause_set[`RC_WDT] <= wdt_rst_req;
            rst_cause_set[`RC_PMU] <= pmu_rst_req;
            rst_cause_set[`RC_SW]  <= sw_rst_req;
        end
    end
endmodule
