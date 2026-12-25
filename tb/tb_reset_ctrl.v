// =============================================================================
// tb_reset_ctrl.v -- self-checking testbench for pgv_reset_ctrl.v
// crit_ok_held is modelled here like the BOD: 0 at once when vok_crit = 0,
// 1 again HOLD clk_aon cycles after vok_crit returns.
// Run from sim/:   sh run_reset_ctrl.sh   (or run_reset_ctrl.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_reset_ctrl;
    localparam STR = 6, HOLD = 5, DEAD = 16;
    reg clk_aon = 0, clk_main = 0, main_run = 1;
    always #37 clk_aon = ~clk_aon;
    always #5  if (main_run) clk_main = ~clk_main;

    reg rst_por_n = 0, vok_crit = 1, test_mode = 0;
    reg wdt = 0, pmu = 0, sw = 0, lockout = 0;
    reg crit_ok_held = 0;
    wire rst_aon_n, rst_sys_n, sys_rst_active, res_ready;
    wire [4:0] rcs;

    pgv_reset_ctrl #(.RST_STRETCH(STR), .MAIN_DEAD(DEAD)) dut (
        .clk_aon(clk_aon), .clk_main(clk_main), .rst_por_n(rst_por_n), .vok_crit(vok_crit),
        .test_mode(test_mode), .crit_ok_held(crit_ok_held), .wdt_rst_req(wdt), .pmu_rst_req(pmu),
        .sw_rst_req(sw), .lockout(lockout), .rst_aon_n(rst_aon_n), .rst_sys_n(rst_sys_n),
        .sys_rst_active(sys_rst_active), .res_ready(res_ready), .rst_cause_set(rcs));

    // BOD-like model of crit_ok_held
    integer good = 0;
    always @(posedge clk_aon or negedge vok_crit or negedge rst_por_n)
        if (!rst_por_n || !vok_crit) begin crit_ok_held <= 0; good = 0; end
        else if (good >= HOLD) crit_ok_held <= 1;
        else good = good + 1;

    // count cause pulses
    integer n_wdt = 0, n_pmu = 0, n_sw = 0;
    always @(posedge clk_aon) begin
        if (rcs[`RC_WDT]) n_wdt = n_wdt + 1;
        if (rcs[`RC_PMU]) n_pmu = n_pmu + 1;
        if (rcs[`RC_SW])  n_sw  = n_sw  + 1;
    end
    // rst_sys_n must only rise right after a clk_main edge
    time last_main = 0; integer async_rel = 0;
    always @(posedge clk_main) last_main = $time;
    always @(posedge rst_sys_n) if ($time - last_main > 1) async_rel = async_rel + 1;

    integer pass = 0, fail = 0;
    task check(input cond, input [8*56-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask
    task aon(input integer n); integer k; begin for (k = 0; k < n; k = k + 1) @(posedge clk_aon); #1; end endtask

    integer n, low;
    initial begin
        $dumpfile("tb_reset_ctrl.vcd"); $dumpvars(0, tb_reset_ctrl);

        // T1 POR
        aon(3);
        check(!rst_aon_n && !rst_sys_n && sys_rst_active && !res_ready, "T1 all resets active during POR");

        // T2 release order + stretch
        rst_por_n = 1;
        n = 0; while (!rst_aon_n) begin aon(1); n = n + 1; end
        check(n >= HOLD,                                         "T2 rst_aon_n waits for crit_ok_held");
        check(!rst_sys_n,                                        "T2 rst_sys_n still low when rst_aon_n releases");
        n = 0; while (!rst_sys_n) begin @(posedge clk_aon); n = n + 1; end
        check(n >= STR,                                          "T2 rst_sys_n held >= RST_STRETCH cycles");
        aon(4);
        check(res_ready && !sys_rst_active,                      "T2 res_ready high after release");
        check(async_rel == 0,                                    "T2 rst_sys_n released on a clk_main edge");

        // T3 critical brown-out: async, both resets
        @(negedge clk_aon); #3 vok_crit = 0; #1;
        check(!rst_aon_n && !rst_sys_n,                          "T3 vok_crit=0: both resets at once (no clock)");
        aon(10); vok_crit = 1;
        aon(HOLD - 2);
        check(!rst_aon_n,                                        "T3 no release before BOD hold time");
        aon(STR + HOLD + 10);
        check(rst_aon_n && rst_sys_n && res_ready,               "T3 released after hold + stretch");

        // T4 WDT pulse: only rst_sys_n, stretched, one cause pulse
        n_wdt = 0;
        @(negedge clk_aon); wdt = 1; @(negedge clk_aon); wdt = 0;
        aon(1);
        check(!rst_sys_n && rst_aon_n,                           "T4 WDT -> rst_sys_n only (AON keeps running)");
        low = 0; while (!rst_sys_n) begin @(posedge clk_aon); low = low + 1; end
        check(low >= STR,                                        "T4 WDT reset stretched");
        check(n_wdt == 1,                                        "T4 exactly one RST_CAUSE.WDT pulse");

        // T5 PMU request as a 10-cycle level: one pulse, reset held
        aon(5); n_pmu = 0;
        @(negedge clk_aon); pmu = 1; aon(10);
        check(!rst_sys_n,                                        "T5 PMU level holds rst_sys_n");
        @(negedge clk_aon); pmu = 0;
        aon(STR + 6);
        check(rst_sys_n && n_pmu == 1,                           "T5 released after level + stretch, one PMU pulse");

        // T6 SW reset
        n_sw = 0; @(negedge clk_aon); sw = 1; @(negedge clk_aon); sw = 0; aon(2);
        check(!rst_sys_n && n_sw == 1,                           "T6 SW reset + one RST_CAUSE.SW pulse");
        aon(STR + 6);

        // T7 lockout holds the system in reset
        @(negedge clk_aon); lockout = 1; aon(40);
        check(!rst_sys_n && rst_aon_n && sys_rst_active,         "T7 lockout keeps rst_sys_n low (40 cycles)");
        @(negedge clk_aon); lockout = 0; aon(STR + 6);
        check(rst_sys_n,                                         "T7 released after lockout drops");

        // T8 test_mode: vok_crit ignored
        test_mode = 1; aon(2);
        @(negedge clk_aon); vok_crit = 0; aon(5);
        check(rst_aon_n && rst_sys_n,                            "T8 test_mode: vok_crit=0 ignored");
        vok_crit = 1; aon(HOLD + 4); test_mode = 0; aon(4);
        check(rst_aon_n && rst_sys_n,                            "T8 normal again after test_mode");

        // T9 clk_main stopped -> res_ready drops; back -> res_ready returns
        main_run = 0; aon(DEAD + 8);
        check(!res_ready,                                        "T9 clk_main stopped -> res_ready = 0");
        main_run = 1; aon(10);
        check(res_ready,                                         "T9 clk_main back -> res_ready = 1");

        check(async_rel == 0,                                    "T10 every rst_sys_n release synced to clk_main");

        $display("--------------------------------------------");
        $display("tb_reset_ctrl: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #2_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
