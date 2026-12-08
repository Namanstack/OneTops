// =============================================================================
// tb_bod.v -- self-checking testbench for bod_digital.v
// One check per promise in the spec. Prints PASS/FAIL and a final RESULT.
// Run from sim/:   .\run_bod.bat      (or: sh run_bod.sh)
// =============================================================================
`timescale 1ns/1ps
module tb_bod;

    // ---------------- settings for this test ----------------
    localparam NH = 8;            // small N_HOLD so the test is fast

    // ---------------- signals that drive the block ----------------
    reg        clk = 0;
    reg        por_n = 0;         // power-on reset pin
    reg        vok_warn = 1;      // 1 = OK
    reg        vok_crit = 1;      // 1 = OK
    reg        test_mode = 0;
    reg        warn_en = 1;
    reg  [7:0] n_low  = 8'd4;
    reg  [7:0] m_high = 8'd8;
    reg        warn_seen_clr = 0;
    reg        crit_seen_clr = 0;

    // In the real chip, rst_aon_n = POR AND vok_crit (reset controller).
    wire rst_aon_n = por_n & (vok_crit | test_mode);

    // ---------------- outputs we check ----------------
    wire warn_sync, bod_ready, crit_ok_held, warn_seen, crit_seen;

    // ---------------- the block under test ----------------
    bod_digital #(.N_HOLD(NH)) dut (
        .clk_aon(clk), .rst_aon_n(rst_aon_n), .rst_por_n(por_n), .test_mode(test_mode),
        .vok_warn(vok_warn), .vok_crit(vok_crit),
        .warn_en(warn_en), .n_low(n_low), .m_high(m_high),
        .warn_seen_clr(warn_seen_clr), .crit_seen_clr(crit_seen_clr),
        .warn_sync(warn_sync), .bod_ready(bod_ready), .crit_ok_held(crit_ok_held),
        .warn_seen(warn_seen), .crit_seen(crit_seen));

    // ---------------- clock: 10 ns period ----------------
    always #5 clk = ~clk;

    // ---------------- helpers ----------------
    integer pass = 0, fail = 0;

    task check(input cond, input [8*56-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s   (time %0t)", name, $time); end
        end
    endtask

    // wait n clock ticks; change inputs just after the edge
    task tick(input integer n);
        integer k;
        begin for (k = 0; k < n; k = k + 1) @(posedge clk); #1; end
    endtask

    // 1-clock pulse on a W1C clear input
    task pulse_warn_clr; begin warn_seen_clr = 1; tick(1); warn_seen_clr = 0; end endtask
    task pulse_crit_clr; begin crit_seen_clr = 1; tick(1); crit_seen_clr = 0; end endtask

    // ---------------- the tests ----------------
    initial begin
        $dumpfile("tb_bod.vcd");
        $dumpvars(0, tb_bod);

        // ===== power-on =====
        tick(3);
        check(crit_ok_held === 1'b0,            "T1 crit_ok_held = 0 during power-on reset");
        por_n = 1;
        tick(2);
        check(warn_sync === 1'b0,               "T1 no warning right after reset");

        // ===== T2: filter becomes ready =====
        tick(m_high + 4);
        check(bod_ready === 1'b1,               "T2 bod_ready = 1 after M_HIGH good clocks");
        tick(NH + 4);
        check(crit_ok_held === 1'b1,            "T2 crit_ok_held = 1 after N_HOLD clocks");

        // ===== T3: short glitch ignored =====
        vok_warn = 0; tick(2); vok_warn = 1;            // 2 clocks low < N_LOW = 4
        tick(10);
        check(warn_sync === 1'b0,               "T3 2-clock glitch is ignored");
        check(warn_seen === 1'b0,               "T3 glitch does not set warn_seen");

        // ===== T4: real low voltage =====
        vok_warn = 0;
        tick(n_low + 3);                                // sync + N_LOW + margin
        check(warn_sync === 1'b1,               "T4 warning after N_LOW low clocks");
        tick(1);                                        // warn_seen is 1 clock later
        check(warn_seen === 1'b1,               "T4 warn_seen set (1 clock later)");

        // ===== T5: clears only after M_HIGH =====
        vok_warn = 1;
        tick(m_high / 2);
        check(warn_sync === 1'b1,               "T5 still warning before M_HIGH");
        tick(m_high + 4);
        check(warn_sync === 1'b0,               "T5 warning clears after M_HIGH");
        check(warn_seen === 1'b1,               "T7 warn_seen stays 1 after recovery");

        // ===== T7: firmware clears warn_seen =====
        pulse_warn_clr;
        tick(1);
        check(warn_seen === 1'b0,               "T7 warn_seen cleared by W1C");

        // ===== T6: warn_en = 0 =====
        warn_en = 0;
        vok_warn = 0; tick(n_low + 4);
        check(warn_sync === 1'b0,               "T6 warn_en=0 blocks the warning");
        vok_warn = 1; tick(m_high + 4);
        warn_en = 1;

        // ===== T8: N_LOW = 0 treated as 1 =====
        n_low = 8'd0;
        vok_warn = 0; tick(5);
        check(warn_sync === 1'b1,               "T8 N_LOW=0 still warns (treated as 1)");
        vok_warn = 1; tick(m_high + 4);
        n_low = 8'd4;
        pulse_warn_clr;

        // ===== T9: critical drop =====
        @(negedge clk);                                 // drop between clock edges
        vok_crit = 0;
        #1;
        check(crit_ok_held === 1'b0,            "T9 crit_ok_held = 0 instantly (no clock)");
        tick(5);

        // ===== T10: wait N_HOLD before release =====
        vok_crit = 1;
        tick(NH - 2);
        check(crit_ok_held === 1'b0,            "T10 not released before N_HOLD");
        tick(6);
        check(crit_ok_held === 1'b1,            "T10 released after N_HOLD");

        // ===== T11: bounce restarts the count =====
        vok_crit = 0; tick(2);
        vok_crit = 1; tick(NH - 3);
        vok_crit = 0; tick(1);                          // bounce
        vok_crit = 1; tick(NH - 2);
        check(crit_ok_held === 1'b0,            "T11 bounce restarts the hold count");
        tick(6);
        check(crit_ok_held === 1'b1,            "T11 released after a clean N_HOLD");

        // ===== T12: crit_seen survives the critical reset =====
        check(crit_seen === 1'b1,               "T12 crit_seen set and survived rst_aon_n");
        pulse_crit_clr;
        tick(1);
        check(crit_seen === 1'b0,               "T12 crit_seen cleared by W1C");

        // ===== T13: test_mode ignores vok_crit =====
        test_mode = 1;
        vok_crit = 0; tick(5);
        check(crit_ok_held === 1'b1,            "T13 test_mode ignores vok_crit");
        vok_crit = 1; test_mode = 0; tick(3);

        // ---------------- summary ----------------
        $display("--------------------------------------------");
        $display("tb_bod: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS");
        else           $display("RESULT: FAIL");
        $finish;
    end
endmodule
