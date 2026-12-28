// =============================================================================
// tb_top_sleep.v -- the PMU in the REAL chip, driven by firmware (sw/app/sleep.S)
// Sleep and wake, resets during sleep, low voltage, failed wakes and lockout,
// then 400 random rounds. A monitor checks every CPU clock stop: the core must
// have finished its work, unless the stop was forced (then a reset must follow).
// Run from sim/:   sh run_top_sleep.sh
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_top_sleep;
    reg clk_main = 0, clk_aon = 0;
    always #5  clk_main = ~clk_main;
    always #37 clk_aon  = ~clk_aon;
    reg  rst_por_n = 0, vok_warn = 1, vok_crit = 1, ext_wake = 0;
    wire uart_tx, safe_state;
    wire [3:0] dbg;

    pgv_top #(.N_HOLD(8), .RST_STRETCH(4), .ROM_HEX("../sw/boot/boot.hex"), .UART_DIV(16)) dut (
        .clk_main(clk_main), .clk_aon(clk_aon), .rst_por_n(rst_por_n), .vok_warn(vok_warn),
        .vok_crit(vok_crit), .ext_wake(ext_wake), .test_mode(1'b0), .uart_rx(1'b1),
        .uart_tx(uart_tx), .safe_state(safe_state), .dbg(dbg));

    integer pass = 0, fail = 0, unsafe = 0, early = 0, n, i, k, hb;
    task check(input cond, input [8*60-1:0] name);
        begin
            if (cond === 1'b1) begin pass = pass + 1; $display("PASS  %0s", name); end
            else begin fail = fail + 1; $display("FAIL  %0s  (t=%0t state=%0d)", name, $time, dut.pmu_state); end
        end
    endtask

    // ---- monitors ----
    reg cpu_on_d = 0, sysr_d = 0;
    always @(posedge clk_main) begin
        cpu_on_d <= dut.u_clk.cpu_en_s & dut.rst_sys_n;
        if (cpu_on_d && dut.rst_sys_n && !dut.u_clk.cpu_en_s &&
            !(dut.u_core.cpu_quiesced && dut.halt_req_m)) unsafe = unsafe + 1;
        // the core must not start before the PMU says ACTIVE
        if (dut.rst_sys_n && dut.ibus_req && dut.u_core.pc_f == 0 && dut.pmu_state != `PMU_ACTIVE) early = early + 1;
    end
    always @(posedge clk_aon) if (dut.sys_rst_active === 1'b1 && dut.rst_aon_n && dut.pmu_state == `PMU_ACTIVE
                                  && sysr_d) early = early + 1;
    always @(posedge clk_aon) sysr_d <= dut.sys_rst_active;

    task aon(input integer c); repeat (c) @(negedge clk_aon); endtask
    task wait_st(input [2:0] s, input integer max, input [8*60-1:0] name);
        begin n = 0; while (dut.pmu_state !== s && n < max) begin aon(1); n = n + 1; end check(dut.pmu_state === s, name); end
    endtask
    task cmd(input [31:0] c, input [31:0] wt); begin dut.u_dmem.mem[5] = wt; dut.u_dmem.mem[1] = c; end endtask
    task alive(input [8*60-1:0] name);
        begin hb = dut.u_dmem.mem[2]; aon(60); check(dut.u_dmem.mem[2] > hb && !dut.core_fault, name); end
    endtask
    task chip_on;      // power-on with the program already in IMEM
        begin
            rst_por_n = 0; vok_warn = 1; vok_crit = 1; ext_wake = 0; aon(3);
            for (k = 0; k < 8; k = k + 1) dut.u_dmem.mem[k] = 0;
            rst_por_n = 1; #1 force dut.u_sys.boot_valid = 1'b1; aon(2); release dut.u_sys.boot_valid;
            n = 0; while (dut.u_dmem.mem[2] == 0 && n < 400) begin aon(1); n = n + 1; end
        end
    endtask

    initial begin
        if ($test$plusargs("vcd")) begin $dumpfile("tb_top_sleep.vcd"); $dumpvars(0, tb_top_sleep); end
        $readmemh("../sw/app/sleep.hex", dut.u_imem.mem, 0, 31);
        chip_on; check(dut.u_dmem.mem[0] == 1 && dut.pmu_state == `PMU_ACTIVE, "T1 chip boots, firmware runs");
        alive("T1 heartbeat");

        cmd(5, 1); wait_st(`PMU_SLEEP, 200, "T2 firmware enters SLEEP"); aon(2);
        hb = dut.u_dmem.mem[2];
        check(!dut.u_clk.cpu_en_s && !dut.u_clk.mem_en_s && !dut.u_clk.per_en_s, "T2 all three clocks stopped");
        aon(20); check(dut.u_dmem.mem[2] == hb && dbg[1:0] == 2'b10,             "T2 core frozen, dbg shows SLEEP");
        wait_st(`PMU_ACTIVE, 100, "T2 wake timer wakes the chip"); aon(80);
        check(dut.u_dmem.mem[4] == 1 && dut.u_dmem.mem[3][6:4] == 3'b001,        "T2 firmware resumes, cause = timer");
        check(dut.u_dmem.mem[0] == 1,                                            "T2 no reboot");

        cmd(3, 0); wait_st(`PMU_IDLE, 200, "T3 firmware enters IDLE");
        ext_wake = 1; wait_st(`PMU_ACTIVE, 40, "T3 ext_wake pin wakes"); ext_wake = 0; aon(80);
        check(dut.u_dmem.mem[4] == 2 && dut.u_dmem.mem[3][6:4] == 3'b010,        "T3 firmware resumes, cause = ext");

        cmd(5, 0); wait_st(`PMU_SLEEP, 200, "T4 asleep without a wake source"); aon(5);
        force dut.wdt_rst_req = 1'b1; aon(2); release dut.wdt_rst_req; aon(3);
        wait_st(`PMU_ACTIVE, 100, "T4 watchdog reset in SLEEP restarts the chip"); aon(60);
        check(dut.u_dmem.mem[0] == 2,                                            "T4 firmware rebooted"); alive("T4 heartbeat");

        vok_warn = 0; wait_st(`PMU_SLEEP, 100, "T5 low supply forces SLEEP"); aon(100);
        check(dut.pmu_state == `PMU_SLEEP && dut.sleep_class == `SLP_DEEP,       "T5 stays down, class DEEP");
        vok_warn = 1; wait_st(`PMU_ACTIVE, 100, "T5 recovers"); alive("T5 same program continues");
        check(dut.u_dmem.mem[0] == 2,                                            "T5 no reboot");

        force dut.cpu_quiesced_a = 1'b0; vok_warn = 0; n=0; while (dut.cpu_en && n<200) begin aon(1); n=n+1; end check(!dut.cpu_en && !dut.rst_sys_n, "T6 silent core: stopped only under reset");
        release dut.cpu_quiesced_a; vok_warn = 1; aon(60); wait_st(`PMU_ACTIVE, 100, "T6 recovers"); aon(60);
        check(dut.u_dmem.mem[0] == 3 && dut.u_sys.rst_cause[`RC_PMU],            "T6 through a PMU reset"); alive("T6 heartbeat");

        // random rounds: sleep requests, wakes and supply dips at any offset
        for (i = 0; i < 400; i = i + 1) begin
            cmd(($random & 1) ? 5 : 3, 1); aon($unsigned($random) % 40);
            ext_wake = $random; aon($unsigned($random) % 12);
            vok_warn = $random; aon($unsigned($random) % 40);
            ext_wake = 0; vok_warn = 1; aon($unsigned($random) % 60);
        end
        aon(200); check(dut.pmu_state == `PMU_ACTIVE,                            "T7 ACTIVE after 400 random rounds");
        alive("T7 firmware still alive, no fault"); check(dut.u_dmem.mem[0] == 3, "T7 no unexpected reboot");
        // sleep cancelled at once, then a low supply at every small offset
        for (i = 0; i < 60; i = i + 1) begin
            aon(60); force dut.wake_evt = 1'b1; cmd(5, 0);
            n = 0; while (dut.pmu_state !== `PMU_ENTERING && n < 200) begin aon(1); n = n + 1; end
            release dut.wake_evt; #((i % 6) * 12); aon(i / 6);
            force dut.warn_sync = 1'b1; aon(60); release dut.warn_sync;
        end
        aon(200); alive("T8 alive after cancelled sleep + low supply");
        check(unsafe == 0,                                                       "T8 core clock never stopped mid-work");

        // clk_main lost: failed wakes -> reset -> SYS lockout
        cmd(5, 0); wait_st(`PMU_SLEEP, 200, "T9 asleep"); force dut.res_ready = 1'b0;
        for (i = 0; i < 4; i = i + 1) begin ext_wake = 1; aon(1300); ext_wake = 0; aon(10); end
        check(dut.lockout && safe_state && !dut.cpu_en && !dut.mem_en && !dut.per_en, "T9 lockout, SAFE_STATE high, clocks off");
        check(dut.u_sys.fail_cnt == 4,                                           "T9 SYS counted 3 failures + 1 WDT reset");
        release dut.res_ready;
        vok_crit = 0; aon(3); vok_crit = 1; aon(100); check(!dut.cpu_en && safe_state, "T9 lockout survives a brown-out");
        chip_on; check(dut.pmu_state == `PMU_ACTIVE && !dut.lockout,             "T9 power-on clears it"); alive("T9 heartbeat");
        check(early == 0,                                                        "T10 core never ran before ACTIVE");

        $display("--------------------------------------------");
        $display("tb_top_sleep: %0d passed, %0d failed (unsafe %0d, early %0d)", pass, fail, unsafe, early);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #30_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
