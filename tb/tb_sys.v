// =============================================================================
// tb_sys.v -- self-checking testbench for pgv_sys.v
// Run from sim/:   sh run_sys.sh   (or run_sys.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_sys;
    reg clk = 0; always #37 clk = ~clk;
    reg rst_por_n = 0, rst_aon_n = 0;

    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [7:0]  paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;

    reg  [4:0]  rcs = 0;
    reg         crit_ok_held = 1, fail_pulse = 0, sys_rst_active = 0, core_fault = 0, res_ready = 1;
    reg  [2:0]  cf_cause = 0, pmu_state = `PMU_ACTIVE, apb_flags = 0;
    wire        sw_rst_req, lockout, aon_lock, safe_state;
    wire [3:0]  dbg;

    pgv_sys dut (.clk_aon(clk), .rst_por_n(rst_por_n), .rst_aon_n(rst_aon_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .rst_cause_set(rcs), .crit_ok_held(crit_ok_held), .fail_pulse(fail_pulse),
        .sys_rst_active(sys_rst_active), .core_fault(core_fault), .core_fault_cause(cf_cause),
        .pmu_state(pmu_state), .res_ready(res_ready), .apb_err_flags(apb_flags),
        .sw_rst_req(sw_rst_req), .lockout(lockout), .aon_lock(aon_lock),
        .safe_state(safe_state), .dbg(dbg));

    localparam RC = 8'h00, FAIL = 8'h04, BOOT = 8'h08, SWRST = 8'h0C, LOCK = 8'h10,
               CF = 8'h14, DBG = 8'h18, LIM = 8'h1C, APBS = 8'h20;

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
    task aon_reset; begin @(negedge clk); rst_aon_n = 0; clocks(3); @(negedge clk); rst_aon_n = 1; clocks(2); end endtask

    integer n_sw = 0;
    always @(posedge clk) if (sw_rst_req) n_sw = n_sw + 1;

    initial begin
        $dumpfile("tb_sys.vcd"); $dumpvars(0, tb_sys);
        clocks(3);
        check(safe_state === 1'b1,                               "T1 SAFE_STATE high during POR");
        rst_por_n = 1; clocks(2); rst_aon_n = 1; clocks(2);

        // T1 reset values
        rd(RC);   check(r == 32'h1,                              "T1 RST_CAUSE = POR");
        rd(FAIL); check(r == 32'h0,                              "T1 FAIL_CNT = 0, no lockout");
        rd(LIM);  check(r == 32'd4,                              "T1 LOCKOUT_LIMIT = 4");
        check(safe_state === 1'b0,                               "T1 SAFE_STATE low after reset");

        // T2 W1C
        wr(RC, 32'h1); rd(RC); check(r == 0,                     "T2 RST_CAUSE.POR cleared by W1C");

        // T3 WDT cause + fail count
        @(negedge clk); rcs = 5'b00100; @(negedge clk); rcs = 0; clocks(1);
        rd(RC);   check(r[`RC_WDT] == 1,                         "T3 WDT pulse -> RST_CAUSE.WDT");
        rd(FAIL); check(r[7:0] == 1,                             "T3 WDT reset counted in FAIL_CNT");

        // T4 CRIT: crit_ok_held falls (asynchronously)
        #13 crit_ok_held = 0; clocks(4);
        rd(RC); check(r[`RC_CRIT] == 1,                          "T4 crit_ok_held fall -> RST_CAUSE.CRIT");
        check(safe_state === 1'b1,                               "T4 SAFE_STATE high while supply critical");
        crit_ok_held = 1; clocks(3);

        // T5 POR-only registers survive an AON reset; rst_aon_n ones do not
        wr(BOOT, 1); wr(LIM, 6); wr(DBG, 1); wr(LOCK, `PGV_AON_LOCK_KEY);
        check(aon_lock === 1'b1,                                 "T5 AON_WR_LOCK key -> aon_lock");
        aon_reset;
        rd(BOOT); check(r == 1,                                  "T5 SYS_BOOT.VALID survived rst_aon_n");
        rd(LIM);  check(r == 6,                                  "T5 LOCKOUT_LIMIT survived rst_aon_n");
        rd(RC);   check(r[`RC_WDT] && r[`RC_CRIT],               "T5 RST_CAUSE survived rst_aon_n");
        check(aon_lock === 1'b0,                                 "T5 aon_lock cleared by rst_aon_n");
        rd(DBG);  check(r == 0,                                  "T5 DBG_CTRL cleared by rst_aon_n");

        // T6 software reset key
        n_sw = 0;
        wr(SWRST, 32'h1234); clocks(2); check(n_sw == 0,         "T6 wrong key -> no reset");
        wr(SWRST, `PGV_SWRST_KEY); clocks(2); check(n_sw == 1,   "T6 SWRST key -> one sw_rst_req pulse");

        // T7 lock blocks writes
        wr(LOCK, `PGV_AON_LOCK_KEY);
        wr(LIM, 2); rd(LIM); check(r == 6,                       "T7 LOCKOUT_LIMIT write ignored when locked");
        wr(DBG, 1); rd(DBG); check(r == 0,                       "T7 DBG_CTRL write ignored when locked");
        wr(LOCK, 0); rd(LOCK); check(r == 1,                     "T7 lock cannot be undone by software");
        aon_reset;

        // T8 lockout after LIMIT failures, not cleared by FAIL clear
        wr(FAIL, 32'h8000_0000); rd(FAIL); check(r[7:0] == 0,   "T8 FAIL_CNT clear");
        wr(LIM, 3);
        repeat (3) begin @(negedge clk); fail_pulse = 1; @(negedge clk); fail_pulse = 0; end
        clocks(2);
        check(lockout === 1'b1 && safe_state === 1'b1,           "T8 3 failures (LIMIT=3) -> lockout + SAFE_STATE");
        wr(FAIL, 32'h8000_0000); rd(FAIL);
        check(r[8] == 1 && lockout,                              "T8 lockout stays after FAIL_CNT clear");
        aon_reset;
        check(lockout === 1'b1,                                  "T8 lockout survives rst_aon_n (POR only)");
        @(negedge clk); rst_por_n = 0; rst_aon_n = 0; clocks(2); rst_por_n = 1; clocks(1); rst_aon_n = 1; clocks(2);
        check(lockout === 1'b0,                                  "T8 POR clears lockout");

        // T9 core fault capture
        cf_cause = `FAULT_MIS_LDST; @(negedge clk); core_fault = 1; clocks(2);
        cf_cause = `FAULT_ILLEGAL; clocks(2);
        rd(CF); check(r == {28'h0, `FAULT_MIS_LDST, 1'b1},       "T9 CORE_FAULT latches cause on the rising edge");
        core_fault = 0;

        // T10 APB bridge flags
        apb_flags = 3'b101; clocks(3);
        rd(APBS); check(r == 32'h5,                              "T10 APB_STATUS shows bridge flags (synced)");
        apb_flags = 0;

        // T11 debug pins
        pmu_state = `PMU_SLEEP; clocks(2);
        check(dbg[1:0] == 2'b10 && dbg[2] == 1,                  "T11 dbg[1:0]=SLEEP code, dbg[2]=res_ready");
        core_fault = 1; clocks(2); check(dbg[3] == 1,            "T11 dbg[3] = core_fault (DBG_CTRL=0)");
        core_fault = 0; wr(DBG, 1);
        begin : hb
            integer k, toggles; reg last; toggles = 0; last = dbg[3];
            for (k = 0; k < 600; k = k + 1) begin @(posedge clk); if (dbg[3] != last) toggles = toggles + 1; last = dbg[3]; end
            check(toggles >= 2,                                  "T11 dbg[3] = heartbeat when DBG_CTRL=1");
        end

        // T12 bad address
        wr(8'h24, 0); check(err_seen === 1'b1,                   "T12 offset 0x24 -> PSLVERR");
        rd(8'h02);    check(err_seen === 1'b1,                   "T12 misaligned -> PSLVERR");
        rd(APBS);     check(err_seen === 1'b0,                   "T12 good offset -> no PSLVERR");

        $display("--------------------------------------------");
        $display("tb_sys: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #5_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
