// =============================================================================
// tb_wake_timer.v -- self-checking testbench for pgv_wake_timer.v
// Run from sim/:   sh run_wake_timer.sh   (or run_wake_timer.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_wake_timer;
    reg clk = 0, rst_n = 0;
    always #15 clk = ~clk;

    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [7:0]  paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;
    reg         wt_restart = 0;
    wire        wake_evt, tick;

    pgv_wake_timer dut (.clk_aon(clk), .rst_aon_n(rst_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .wt_restart(wt_restart), .wake_evt(wake_evt), .tick(tick));

    localparam CTRL = 8'h00, PRE = 8'h04, PER = 8'h08, STAT = 8'h0C, CNT = 8'h10;

    integer pass = 0, fail = 0;
    task check(input cond, input [8*52-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask
    task clocks(input integer n); begin repeat (n) @(posedge clk); #1; end endtask
    reg err_seen;
    task apb_write(input [7:0] a, input [31:0] d);
        begin
            @(posedge clk); psel <= 1; pwrite <= 1; paddr <= a; pwdata <= d;
            @(posedge clk); penable <= 1;
            @(posedge clk); err_seen = pslverr; psel <= 0; penable <= 0; pwrite <= 0;
            #1;
        end
    endtask
    task apb_read(input [7:0] a, output [31:0] d);
        begin
            @(posedge clk); psel <= 1; pwrite <= 0; paddr <= a;
            @(posedge clk); penable <= 1;
            @(posedge clk); d = prdata; err_seen = pslverr; psel <= 0; penable <= 0;
            #1;
        end
    endtask

    // count wake_evt pulses and their width
    integer evts = 0, ew = 0, ew_max = 0, ticks = 0;
    always @(posedge clk) begin
        if (wake_evt) begin ew = ew + 1; if (ew == 1) evts = evts + 1; end else ew = 0;
        if (ew > ew_max) ew_max = ew;
        if (tick) ticks = ticks + 1;
    end

    reg [31:0] r;
    integer n, t0, e0;

    initial begin
        $dumpfile("tb_wake_timer.vcd"); $dumpvars(0, tb_wake_timer);
        clocks(3); rst_n = 1; clocks(1);

        // T1 reset values
        apb_read(CTRL, r); check(r == 0,                      "T1 EN = 0 after reset");
        apb_read(PRE, r);  check(r == 0,                      "T1 PRESCALE = 0 (/1)");
        check(tick === 1'b1,                                  "T1 tick always 1 with /1");

        // T2 prescaler /4
        apb_write(PRE, 3);
        t0 = ticks; clocks(40);
        check(ticks - t0 == 10,                               "T2 PRESCALE=3 -> 1 tick per 4 clocks");
        apb_write(PRE, 0);

        // T3 restart ignored while EN = 0
        apb_write(PER, 10);
        e0 = evts; wt_restart = 1; clocks(1); wt_restart = 0; clocks(30);
        check(evts == e0,                                     "T3 wt_restart ignored when EN=0");

        // T4 one-shot from wt_restart, exact length
        apb_write(CTRL, 1);
        e0 = evts;
        @(negedge clk); wt_restart = 1; @(negedge clk); wt_restart = 0;
        n = 1; while (!wake_evt && n < 100) begin @(negedge clk); n = n + 1; end
        check(n == 10 + 1,                                    "T4 wake_evt exactly PERIOD ticks after restart");
        clocks(30);
        check(evts == e0 + 1 && ew_max == 1,                  "T4 one 1-cycle pulse (one-shot)");
        apb_read(STAT, r); check(r[0] == 1 && r[1] == 0,      "T4 EXPIRED=1, RUNNING=0");
        apb_write(STAT, 1); apb_read(STAT, r);
        check(r[0] == 0,                                      "T4 EXPIRED cleared by W1C");

        // T5 firmware START, restart mid-way extends the time
        apb_write(PER, 20);
        apb_write(CTRL, 3);
        clocks(10);
        apb_read(STAT, r); check(r[1] == 1,                   "T5 CTRL=EN|START -> RUNNING");
        @(negedge clk); wt_restart = 1; @(negedge clk); wt_restart = 0;   // restart from 0
        n = 1; while (!wake_evt && n < 100) begin @(negedge clk); n = n + 1; end
        check(n == 20 + 1,                                    "T5 restart mid-way counts from 0 again");
        apb_write(STAT, 1);

        // T6 EN=0 stops a running timer
        apb_write(CTRL, 3); clocks(5);
        apb_write(CTRL, 0); e0 = evts; clocks(40);
        apb_read(STAT, r);
        check(evts == e0 && r[1] == 0,                        "T6 EN=0 stops the timer, no event");

        // T7 prescaler applies to the timer
        apb_write(PRE, 1); apb_write(PER, 5); apb_write(CTRL, 3);
        n = 0; while (!wake_evt && n < 100) begin @(negedge clk); n = n + 1; end
        check(n >= 9 && n <= 11,                              "T7 PERIOD=5 at /2 -> about 10 clocks");
        apb_write(PRE, 0); apb_write(STAT, 1);

        // T8 PERIOD saturates
        apb_write(PER, 0);           apb_read(PER, r); check(r == 1,                     "T8 PERIOD=0 saturates to 1");
        apb_write(PER, 32'hFFFFFFFF); apb_read(PER, r); check(r == {`PGV_TMR_W{1'b1}},   "T8 PERIOD huge saturates to max");

        // T9 bad address
        apb_write(8'h14, 0); check(err_seen === 1,            "T9 offset 0x14 -> PSLVERR");
        apb_write(8'h05, 0); check(err_seen === 1,            "T9 misaligned -> PSLVERR");
        apb_write(STAT, 0);  check(err_seen === 0,            "T9 good offset -> no PSLVERR");

        $display("--------------------------------------------");
        $display("tb_wake_timer: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #2_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
