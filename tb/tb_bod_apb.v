// =============================================================================
// tb_bod_apb.v -- self-checking testbench for pgv_bod_apb.v (BOD registers)
// Run from sim/:   sh run_bod_apb.sh   (or run_bod_apb.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_bod_apb;
    localparam NH = 8;
    reg clk = 0; always #37 clk = ~clk;
    reg rst_por_n = 0, rst_aon_n = 0, test_mode = 0;
    reg vok_warn = 1, vok_crit = 1, aon_lock = 0;

    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [7:0]  paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;
    wire        warn_sync, bod_ready, crit_ok_held, crit_seen;

    pgv_bod_apb #(.N_HOLD(NH)) dut (.clk_aon(clk), .rst_aon_n(rst_aon_n), .rst_por_n(rst_por_n),
        .test_mode(test_mode), .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr),
        .pwdata(pwdata), .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .aon_lock(aon_lock), .vok_warn(vok_warn), .vok_crit(vok_crit),
        .warn_sync(warn_sync), .bod_ready(bod_ready), .crit_ok_held(crit_ok_held), .crit_seen(crit_seen));

    localparam CTRL = 8'h00, FILT = 8'h04, STAT = 8'h08, RSV = 8'h0C;

    integer pass = 0, fail = 0;
    task check(input cond, input [8*56-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask
    task clocks(input integer n); begin repeat (n) @(posedge clk); #1; end endtask
    reg err_seen; reg [31:0] r;
    task wr(input [7:0] a, input [31:0] d);
        begin
            @(posedge clk); psel <= 1; pwrite <= 1; paddr <= a; pwdata <= d;
            @(posedge clk); penable <= 1;
            @(posedge clk); err_seen = pslverr; psel <= 0; penable <= 0; pwrite <= 0; #1;
        end
    endtask
    task rd(input [7:0] a);
        begin
            @(posedge clk); psel <= 1; pwrite <= 0; paddr <= a;
            @(posedge clk); penable <= 1;
            @(posedge clk); r = prdata; err_seen = pslverr; psel <= 0; penable <= 0; #1;
        end
    endtask

    initial begin
        $dumpfile("tb_bod_apb.vcd"); $dumpvars(0, tb_bod_apb);
        clocks(3); rst_por_n = 1; rst_aon_n = 1; clocks(NH + 30);

        // T1 reset values
        rd(CTRL); check(r == 32'h1,                                  "T1 BOD_CTRL: WARN_EN=1, LOCK=0");
        rd(FILT); check(r == {16'h0, 8'd16, 8'd4},                   "T1 BOD_FILTER: N_LOW=4, M_HIGH=16");
        rd(STAT); check(r[2:0] == 3'b110,                            "T1 STATUS: ready, crit_ok_held, no warn");
        rd(RSV);  check(r == 0 && !err_seen,                         "T1 0x0C reserved reads 0");

        // T2 filter write
        wr(FILT, {16'h0, 8'd3, 8'd2}); rd(FILT);
        check(r[15:0] == 16'h0302,                                   "T2 N_LOW / M_HIGH write");

        // T3 warning through the registers
        vok_warn = 0; clocks(8);
        check(warn_sync === 1'b1,                                    "T3 vok_warn low -> warn_sync");
        rd(STAT); check(r[0] == 1 && r[3] == 1,                      "T3 STATUS.WARN and WARN_SEEN");
        vok_warn = 1; clocks(8);
        rd(STAT); check(r[0] == 0 && r[3] == 1,                      "T3 warning gone, WARN_SEEN sticky");
        wr(STAT, 32'h08); rd(STAT); check(r[3] == 0,                 "T3 WARN_SEEN cleared by W1C");

        // T4 WARN_EN = 0 masks the warning
        wr(CTRL, 0);
        vok_warn = 0; clocks(8);
        check(warn_sync === 1'b0,                                    "T4 WARN_EN=0 -> no warn_sync");
        vok_warn = 1; clocks(8); wr(CTRL, 1);

        // T5 critical drop: CRIT_SEEN survives rst_aon_n, cleared by W1C
        @(negedge clk); vok_crit = 0; rst_aon_n = 0; clocks(3);
        check(crit_ok_held === 1'b0,                                 "T5 vok_crit low -> crit_ok_held 0");
        vok_crit = 1; clocks(NH + 6); rst_aon_n = 1; clocks(3);
        rd(STAT); check(r[2] == 1 && r[4] == 1,                      "T5 back OK, CRIT_SEEN set (survived reset)");
        wr(STAT, 32'h10); rd(STAT); check(r[4] == 0,                 "T5 CRIT_SEEN cleared by W1C");

        // T6 local LOCK
        wr(CTRL, 32'h3);                                             // WARN_EN=1, LOCK=1
        wr(FILT, 32'h0909); rd(FILT);
        check(r[15:0] == 16'h1004,                                   "T6 LOCK=1: FILTER write ignored");
        wr(CTRL, 32'h0); rd(CTRL);
        check(r == 32'h3,                                            "T6 LOCK=1: CTRL cannot be changed/unlocked");
        @(negedge clk); rst_aon_n = 0; clocks(2); rst_aon_n = 1; clocks(2);
        rd(CTRL); check(r == 32'h1,                                  "T6 reset clears LOCK");

        // T7 global aon_lock
        aon_lock = 1;
        wr(FILT, 32'h0909); rd(FILT);
        check(r[15:0] == 16'h1004,                                   "T7 aon_lock=1: FILTER write ignored");
        wr(STAT, 32'h18);   check(!err_seen,                         "T7 W1C still allowed under aon_lock");
        aon_lock = 0;

        // T8 bad address
        wr(8'h10, 0); check(err_seen === 1'b1,                       "T8 offset 0x10 -> PSLVERR");
        rd(8'h05);    check(err_seen === 1'b1,                       "T8 misaligned -> PSLVERR");
        rd(STAT);     check(err_seen === 1'b0,                       "T8 good offset -> no PSLVERR");

        $display("--------------------------------------------");
        $display("tb_bod_apb: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #2_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
