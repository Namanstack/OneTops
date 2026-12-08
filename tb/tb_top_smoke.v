// =============================================================================
// tb_top_smoke.v -- whole-chip smoke test (runs with stubs AND real blocks)
// Checks the reset / brown-out skeleton that every block depends on:
//   T1  SAFE_STATE high and rst_sys_n low during POR
//   T2  Clean release after POR: rst_aon_n, rst_sys_n, res_ready, SAFE_STATE low
//   T3  RST_CAUSE = POR only after power-on
//   T4  vok_crit = 0 asserts rst_sys_n immediately (async), SAFE_STATE high
//   T5  Release only after N_HOLD cycles of good supply
//   T6  RST_CAUSE.CRIT recorded, POR-only register survived the critical reset
//   T7  No X / Z on any output pin
// Prints PASS / FAIL per check and a final summary.
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_top_smoke;
    localparam NH = 8;               // small N_HOLD for fast simulation

    reg clk_main = 0, clk_aon = 0;
    reg rst_por_n = 0, vok_warn = 1, vok_crit = 1, ext_wake = 0, test_mode = 0, uart_rx = 1;
    wire uart_tx, safe_state;
    wire [3:0] dbg;

    always #5   clk_main = ~clk_main;     // 100 MHz
    always #37  clk_aon  = ~clk_aon;      // ~13.5 MHz, not a multiple: async on purpose

    pgv_top #(.N_HOLD(NH), .RST_STRETCH(4), .ROM_HEX("../sw/boot/boot.hex")) dut (
        .clk_main(clk_main), .clk_aon(clk_aon), .rst_por_n(rst_por_n),
        .vok_warn(vok_warn), .vok_crit(vok_crit), .ext_wake(ext_wake), .test_mode(test_mode),
        .uart_rx(uart_rx), .uart_tx(uart_tx), .safe_state(safe_state), .dbg(dbg));

    integer pass = 0, fail = 0;
    task check(input cond, input [8*48-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask
    task aon_cycles(input integer n); integer k; begin for (k = 0; k < n; k = k + 1) @(posedge clk_aon); end endtask

    initial begin
        $dumpfile("tb_top_smoke.vcd");
        $dumpvars(0, tb_top_smoke);

        // ---------------- T1: during POR ----------------
        aon_cycles(5);
        check(safe_state === 1'b1,           "T1 SAFE_STATE high during POR");
        check(dut.rst_sys_n === 1'b0,        "T1 rst_sys_n asserted during POR");

        // ---------------- T2: release ----------------
        rst_por_n = 1;
        aon_cycles(NH + 20);
        check(dut.rst_aon_n === 1'b1,        "T2 rst_aon_n released");
        check(dut.rst_sys_n === 1'b1,        "T2 rst_sys_n released");
        check(dut.res_ready === 1'b1,        "T2 res_ready high");
        check(safe_state === 1'b0,           "T2 SAFE_STATE low after release");
        check(dbg[2] === 1'b1,               "T2 dbg[2] shows res_ready");

        // ---------------- T3: reset cause ----------------
        check(dut.u_sys.rst_cause === 5'b00001, "T3 RST_CAUSE = POR only");

        // mark a POR-only register so we can see it survive
        force dut.u_sys.boot_valid = 1'b1; aon_cycles(1); release dut.u_sys.boot_valid;
        check(dut.u_sys.boot_valid === 1'b1, "T3 SYS_BOOT.VALID set (test setup)");

        // ---------------- T4: critical brown-out ----------------
        @(negedge clk_main); vok_crit = 0;
        #1;
        check(dut.rst_sys_n === 1'b0,        "T4 rst_sys_n asserts at once (async)");
        check(dut.rst_aon_n === 1'b0,        "T4 rst_aon_n asserts at once (async)");
        aon_cycles(3);
        check(safe_state === 1'b1,           "T4 SAFE_STATE high in brown-out");

        // ---------------- T5: hold before release ----------------
        aon_cycles(10);
        vok_crit = 1;
        aon_cycles(NH - 3);
        check(dut.rst_aon_n === 1'b0,        "T5 still in reset before N_HOLD");
        aon_cycles(20);
        check(dut.rst_aon_n === 1'b1,        "T5 rst_aon_n released after N_HOLD");
        check(dut.rst_sys_n === 1'b1,        "T5 rst_sys_n released after N_HOLD");
        check(safe_state === 1'b0,           "T5 SAFE_STATE low again");

        // ---------------- T6: POR-only evidence ----------------
        check(dut.u_sys.rst_cause[`RC_CRIT] === 1'b1, "T6 RST_CAUSE.CRIT recorded");
        check(dut.u_sys.boot_valid === 1'b1, "T6 POR-only reg survived vok_crit");

        // ---------------- T7: pins clean ----------------
        check(^{uart_tx, safe_state, dbg} !== 1'bx, "T7 no X/Z on output pins");

        $display("--------------------------------------------");
        $display("tb_top_smoke: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
endmodule
