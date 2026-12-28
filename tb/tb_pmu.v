// =============================================================================
// tb_pmu.v -- PMU block test: registers, sleep/wake, low voltage, failures.
// Neighbours are small models; tb_top_sleep.v uses the real ones.
// Run from sim/:   sh run_pmu.sh
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_pmu;
    reg clk = 0, rst_n = 0;
    always #37 clk = ~clk;

    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [7:0]  paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;

    reg  uart_busy = 0, wdt_wake_req = 0, wake_evt = 0, ext_wake = 0, warn = 0, bod_ready = 1;
    reg  res_ok = 1, lockout = 0, aon_lock = 0, sys_rst = 0, core_ok = 1, wdt_ok = 1;
    wire halt_req, sleep_req, wake_start, wt_restart, pmu_rst_req, fail_pulse, cpu_en, mem_en, per_en;
    wire [1:0] sleep_class;
    wire [2:0] st;

    // Core model: answers halt_req after 2 cycles, both ways
    reg [1:0] q = 0;
    always @(posedge clk) q <= {q[0], halt_req & core_ok};
    // Watchdog model: acknowledges one cycle later
    reg ack = 0;
    always @(posedge clk) ack <= sleep_req & wdt_ok;

    pgv_pmu dut (.clk_aon(clk), .rst_aon_n(rst_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .halt_req(halt_req), .cpu_quiesced(q[1]), .uart_busy(uart_busy),
        .sleep_req(sleep_req), .sleep_class(sleep_class), .sleep_ack(ack & sleep_req),
        .wake_start(wake_start), .wdt_wake_req(wdt_wake_req), .wake_evt(wake_evt),
        .ext_wake(ext_wake), .wt_restart(wt_restart), .warn_sync(warn), .bod_ready(bod_ready),
        .res_ready(res_ok), .lockout(lockout), .sys_rst_active(sys_rst), .aon_lock(aon_lock),
        .pmu_rst_req(pmu_rst_req), .fail_pulse(fail_pulse),
        .cpu_en(cpu_en), .mem_en(mem_en), .per_en(per_en), .pmu_state(st));

    integer pass = 0, fail = 0, n_fail = 0, n_wt = 0, n_ws = 0, n_cls = 0, n;
    task check(input cond, input [8*60-1:0] name);
        begin
            if (cond === 1'b1) begin pass = pass + 1; $display("PASS  %0s", name); end
            else begin fail = fail + 1; $display("FAIL  %0s  (t=%0t state=%0d)", name, $time, st); end
        end
    endtask

    reg sr_d = 0; reg [1:0] cls_d = 0;
    always @(posedge clk) begin
        if (rst_n) begin
            n_fail = n_fail + fail_pulse; n_wt = n_wt + wt_restart; n_ws = n_ws + wake_start;
            if (sleep_req && !sr_d && sleep_class != cls_d) n_cls = n_cls + 1;
        end
        sr_d <= sleep_req; cls_d <= sleep_class;
    end

    task tick(input integer k); begin repeat (k) @(negedge clk); end endtask
    reg e; reg [31:0] d, lat;
    task wr(input [7:0] a, input [31:0] v);
        begin
            tick(1); psel = 1; pwrite = 1; paddr = a; pwdata = v;
            tick(1); penable = 1; #1 e = pslverr;
            tick(1); psel = 0; penable = 0; pwrite = 0;
        end
    endtask
    task rd(input [7:0] a);
        begin
            tick(1); psel = 1; pwrite = 0; paddr = a;
            tick(1); penable = 1; #1 d = prdata; e = pslverr;
            tick(1); psel = 0; penable = 0;
        end
    endtask
    task wait_st(input [2:0] s, input integer max, input [8*60-1:0] name);
        begin n = 0; while (st !== s && n < max) begin tick(1); n = n + 1; end check(st === s, name); end
    endtask
    task boot;
        begin
            rst_n = 0; uart_busy = 0; ext_wake = 0; warn = 0; res_ok = 1; lockout = 0; aon_lock = 0;
            sys_rst = 0; core_ok = 1; wdt_ok = 1; tick(5); rst_n = 1;
            n = 0; while (st !== `PMU_ACTIVE && n < 50) begin tick(1); n = n + 1; end
            tick(20);
        end
    endtask
    task wake; begin wake_evt = 1; tick(1); wake_evt = 0; end endtask

    initial begin
        $dumpfile("tb_pmu.vcd"); $dumpvars(0, tb_pmu);
        tick(3);
        check(halt_req && !cpu_en && !sleep_req && st == `PMU_WAKE,   "T1 reset: core held, WAKE");
        boot; check(st == `PMU_ACTIVE && cpu_en && mem_en && per_en && !halt_req, "T1 boots to ACTIVE");

        // ---- registers ----
        rd(8'h20); check(d == 64 && !e,                               "T2 ENTER_TMO reset 64");
        rd(8'h10); check(d == 150,                                    "T2 WAKE_MIN reset 150");
        rd(8'h14); check(d == 600,                                    "T2 WAKE_MAX reset 600");
        rd(8'h2C); check(d == 4,                                      "T2 RETRY_GAP reset 4");
        rd(8'h1C); check(d == 32'h0000_0303,                          "T2 attempts 3, limit 3");
        rd(8'h34); check(e,                                           "T2 unknown offset gives PSLVERR");
        rd(8'h05); check(e,                                           "T2 misaligned offset gives PSLVERR");
        wr(8'h04, 32'h1); check(e && st == `PMU_ACTIVE,               "T2 bad sleep class refused");
        aon_lock = 1; wr(8'h20, 9); check(e,                          "T2 locked setting refused");
        rd(8'h20); check(d == 64,                                     "T2 locked setting unchanged");
        wr(8'h00, 1); check(e,                                        "T2 PMU_CTRL is locked too");

        // ---- SLEEP (works while locked), timer wake ----
        n_wt = 0; n_ws = 0; wr(8'h08, 32'h0F00); wr(8'h04, 32'h5); check(!e, "T3 sleep request is never locked");
        wait_st(`PMU_ENTERING, 5, "T3 ENTERING"); check(cpu_en && halt_req, "T3 clocks still on in ENTERING");
        wait_st(`PMU_SLEEP, 20, "T3 SLEEP");
        check(!cpu_en && !mem_en && !per_en && sleep_class == `SLP_SLEEP, "T3 clocks off, class SLEEP");
        tick(3); check(n_wt == 1,                                     "T3 one wt_restart pulse");
        wake; tick(1); check(st == `PMU_WAKE && mem_en && halt_req,   "T3 WAKE, core still held");
        wait_st(`PMU_ACTIVE, 10, "T3 back to ACTIVE"); check(n_ws == 1, "T3 one wake_start pulse");
        rd(8'h08); check(d[11] && !d[8] && !d[10],                    "T3 WOKE set, no abort");
        rd(8'h28); check(d == 3'b001,                                 "T3 cause timer");

        // ---- IDLE, external wake ----
        uart_busy = 1; wr(8'h04, 32'h3); wait_st(`PMU_IDLE, 30, "T4 IDLE entered with UART busy");
        check(!cpu_en && mem_en && per_en && sleep_class == `SLP_IDLE, "T4 only the CPU clock is off");
        ext_wake = 1; wait_st(`PMU_ACTIVE, 20, "T4 ext_wake wakes"); ext_wake = 0;
        rd(8'h28); check(d == 3'b010,                                 "T4 cause ext");

        // ---- cancelled entry ----
        tick(20); wr(8'h08, 32'h0F00); wr(8'h04, 32'h5);
        wait_st(`PMU_WAKE, 80, "T5 UART busy: SLEEP cancelled");
        check(per_en,                                                 "T5 UART clock kept");
        wait_st(`PMU_ACTIVE, 10, "T5 ACTIVE again"); rd(8'h08); check(d[8], "T5 ENTRY_ABORT set");
        uart_busy = 0; wdt_ok = 0; tick(20); wr(8'h04, 32'h5); tick(40);
        check(cpu_en,                                                 "T5 no gating without sleep_ack");
        wait_st(`PMU_ACTIVE, 60, "T5 no ack: cancelled");

        // ---- DEEP request, watchdog wake, settle time ----
        boot; wr(8'h04, 32'h7); wait_st(`PMU_SLEEP, 20, "T6 DEEP request accepted");
        check(sleep_class == `SLP_DEEP && !mem_en,                    "T6 class DEEP, clocks off");
        wdt_wake_req = 1; tick(1); wdt_wake_req = 0; wait_st(`PMU_ACTIVE, 20, "T6 watchdog wakes");
        warn = 1; tick(8); check(st == `PMU_ACTIVE,                   "T6 no new entry before the settle time");
        wait_st(`PMU_SLEEP, 40, "T6 then the low supply is served");

        // ---- low voltage ----
        boot; warn = 1; wait_st(`PMU_SLEEP, 40, "T7 warning forces SLEEP");
        check(sleep_class == `SLP_DEEP,                               "T7 class DEEP");
        wake; tick(50); check(st == `PMU_SLEEP,                       "T7 wake waits for the supply");
        rd(8'h08); check(d[3] && d[14] && !d[10],                     "T7 LOWV and WARN set, not forced");
        warn = 0; wait_st(`PMU_ACTIVE, 20, "T7 recovers with the supply");

        // ---- stuck core + low supply: reset first, clocks off after ----
        boot; core_ok = 0; warn = 1; wait_st(`PMU_WAKE_FAIL, 100, "T8 stuck core: reset requested");
        tick(20); check(pmu_rst_req && cpu_en && mem_en,              "T8 clocks kept until the reset is seen");
        sys_rst = 1; tick(3); check(pmu_rst_req && !cpu_en && !mem_en, "T8 clocks off under reset");
        tick(30); check(pmu_rst_req && !cpu_en,                       "T8 reset held while the supply is low");
        warn = 0; core_ok = 1; tick(2); check(!pmu_rst_req && st == `PMU_WAKE, "T8 supply back: reset released");
        tick(10); check(st == `PMU_WAKE,                              "T8 old res_ready ignored during reset");
        sys_rst = 0; wait_st(`PMU_ACTIVE, 10, "T8 runs after reset");
        rd(8'h08); check(d[10],                                       "T8 FORCED_STOP set");

        // ---- system reset during sleep ----
        boot; wr(8'h04, 32'h5); wait_st(`PMU_SLEEP, 20, "T9 asleep"); sys_rst = 1; tick(2);
        check(st == `PMU_WAKE && mem_en,                              "T9 system reset wakes the PMU");
        sys_rst = 0; wait_st(`PMU_ACTIVE, 10, "T9 ACTIVE after reset");

        // ---- failed wakes, then lockout ----
        boot; wr(8'h10, 0); tick(2); wr(8'h04, 32'h5); wait_st(`PMU_SLEEP, 20, "T10 asleep"); tick(3);
        res_ok = 0; n_fail = 0; n_wt = 0; wake;
        n = 0; while (st == `PMU_WAKE && n < 1000) begin tick(1); n = n + 1; end
        check(n == 24*7 + 2*4 && n_fail == 1 && st == `PMU_SLEEP,     "T10 24+48+96 cycles + 2 gaps, then SLEEP");
        tick(3); check(n_wt == 1,                                     "T10 wake timer restarted after failure");
        wake; tick(300); check(n_fail == 2 && st == `PMU_SLEEP,       "T10 second failure");
        wake; tick(300); check(n_fail == 3 && pmu_rst_req,            "T10 third failure requests reset");
        sys_rst = 1; tick(4); sys_rst = 0; tick(300);
        check(n_fail == 4 && pmu_rst_req,                             "T10 fourth failure: SYS will lock out");
        lockout = 1; tick(2);
        check(!cpu_en && !mem_en && !per_en && !pmu_rst_req && sleep_class == `SLP_DEEP, "T10 lockout: all clocks off");
        res_ok = 1; sys_rst = 1; wake; wdt_wake_req = 1; tick(50); wdt_wake_req = 0;
        check(!cpu_en && !mem_en && halt_req,                         "T10 nothing wakes a locked PMU");
        rst_n = 0; tick(3); rst_n = 1; tick(20); check(!cpu_en,       "T10 still locked after rst_aon_n");

        // ---- learned wake timeout: first attempt = 1.5 x slowest good wake ----
        boot; wr(8'h04, 32'h5); wait_st(`PMU_SLEEP, 20, "T13 asleep"); res_ok = 0; wake; tick(100); res_ok = 1;
        wait_st(`PMU_ACTIVE, 10, "T13 slow but good wake"); rd(8'h18); lat = d;
        check(lat >= 100 && lat < 106,                                "T13 WAKE_LAT learned");
        wr(8'h10, 0); tick(20); wr(8'h04, 32'h5); wait_st(`PMU_SLEEP, 20, "T13 asleep again"); res_ok = 0; wake;
        n = 0; while (mem_en !== 1'b1 && n < 10) begin tick(1); n = n + 1; end
        n = 0; while (mem_en && n < 1000) begin tick(1); n = n + 1; end
        check(n == (3*lat + 1)/2,                                     "T13 first timeout is 1.5 x WAKE_LAT");
        res_ok = 1; wait_st(`PMU_ACTIVE, 20, "T13 retry succeeds");
        wr(8'h14, 60); tick(20); wr(8'h04, 32'h5); wait_st(`PMU_SLEEP, 20, "T13 asleep, WAKE_MAX 60"); res_ok = 0; wake;
        n = 0; while (mem_en !== 1'b1 && n < 10) begin tick(1); n = n + 1; end
        n = 0; while (mem_en && n < 1000) begin tick(1); n = n + 1; end
        check(n == 60,                                                "T13 WAKE_MAX caps the timeout"); res_ok = 1;

        boot; lockout = 1; tick(2); check(!cpu_en && !mem_en,         "T11 lockout from ACTIVE");
        check(n_cls == 0,                                             "T12 sleep_class always stable before sleep_req");

        $display("--------------------------------------------");
        $display("tb_pmu: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #2_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
