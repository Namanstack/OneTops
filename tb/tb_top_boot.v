// =============================================================================
// tb_top_boot.v -- whole-chip boot test through the REAL pgv_top
//
// Power-on -> Boot ROM prints 'P' -> testbench sends sw/app/hello.hex over
// the UART pin (first with a wrong checksum, which must give 'E') -> 'K' ->
// program runs from IMEM and talks to UART, DMEM and the AON registers
// (SYS, BOD) through the APB bridge -> software reset -> Boot ROM sees
// SYS_BOOT.VALID and jumps straight back into IMEM (no reload).
//
// Expected UART text:  P E P K H I 1 6 !  H I A 6 !
//   '1' = RST_CAUSE POR,  'A' = POR + SW (0x11),  '6' = BOD ready + supply OK
// Run from sim/:   sh run_top_boot.sh   (or run_top_boot.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_top_boot;
    localparam DIV = 16;                        // clk_main cycles per UART bit
    localparam BIT = DIV * 10;                  // ns per bit (clk_main = 100 MHz)

    reg clk_main = 0, clk_aon = 0;
    always #5  clk_main = ~clk_main;
    always #37 clk_aon  = ~clk_aon;             // not a multiple: truly async

    reg  rst_por_n = 0, vok_warn = 1, vok_crit = 1, ext_wake = 0, test_mode = 0, uart_rx = 1;
    wire uart_tx, safe_state;
    wire [3:0] dbg;

    pgv_top #(.N_HOLD(8), .RST_STRETCH(4), .ROM_HEX("../sw/boot/boot.hex"), .UART_DIV(DIV)) dut (
        .clk_main(clk_main), .clk_aon(clk_aon), .rst_por_n(rst_por_n),
        .vok_warn(vok_warn), .vok_crit(vok_crit), .ext_wake(ext_wake), .test_mode(test_mode),
        .uart_rx(uart_rx), .uart_tx(uart_tx), .safe_state(safe_state), .dbg(dbg));

    // ---------------- program to load ----------------
    reg [31:0] app [0:255];
    integer n_app, fd, rc;
    initial begin                               // read hello.hex line by line
        n_app = 0;
        fd = $fopen("../sw/app/hello.hex", "r");
        if (fd == 0) begin $display("ERROR: cannot open ../sw/app/hello.hex"); $finish; end
        while (!$feof(fd) && n_app < 256) begin
            rc = $fscanf(fd, "%h\n", app[n_app]);
            if (rc == 1) n_app = n_app + 1;
        end
        $fclose(fd);
    end

    // ---------------- UART receiver (chip -> host) ----------------
    reg [8*64-1:0] text = 0;                    // received characters
    integer n_rx = 0;
    reg [7:0] b;
    integer i;
    always begin
        @(negedge uart_tx);
        #(BIT/2);
        if (uart_tx == 1'b0) begin
            #(BIT);
            for (i = 0; i < 8; i = i + 1) begin b[i] = uart_tx; #(BIT); end
            text = {text[8*63-1:0], b};
            n_rx = n_rx + 1;
            $display("  [%t] UART chip -> host: '%c'", $realtime, b);
        end
    end

    // ---------------- UART sender (host -> chip) ----------------
    task send_byte(input [7:0] v);
        integer k;
        begin
            uart_rx = 0; #(BIT);
            for (k = 0; k < 8; k = k + 1) begin uart_rx = v[k]; #(BIT); end
            uart_rx = 1; #(2*BIT);              // stop + gap
        end
    endtask
    task send_word(input [31:0] w);
        begin send_byte(w[7:0]); send_byte(w[15:8]); send_byte(w[23:16]); send_byte(w[31:24]); end
    endtask
    task wait_chars(input integer n, input integer max_us);
        integer t;
        begin t = 0; while (n_rx < n && t < max_us) begin #1000; t = t + 1; end end
    endtask

    integer pass = 0, fail = 0;
    task check(input cond, input [8*60-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask

    reg [31:0] sum;
    initial begin
        $timeformat(-6, 1, " us", 9);
        $dumpfile("tb_top_boot.vcd"); $dumpvars(0, tb_top_boot);
        #1000 rst_por_n = 1;

        // ---- T1 boot ROM prompt ----
        wait_chars(1, 200);
        check(n_rx == 1 && text[7:0] == "P",                       "T1 after power-on the boot ROM sends 'P'");

        // ---- T2 wrong checksum -> 'E' and a new prompt ----
        sum = 0;
        send_word(n_app);
        for (i = 0; i < n_app; i = i + 1) begin send_word(app[i]); sum = sum + app[i]; end
        send_word(sum + 1);
        wait_chars(3, 200);
        check(text[23:0] == "PEP",                                 "T2 bad checksum -> 'E', then 'P' again");
        check(dut.u_sys.boot_valid === 1'b0,                       "T2 SYS_BOOT.VALID stays 0");

        // ---- T3 correct load ----
        send_word(n_app);
        for (i = 0; i < n_app; i = i + 1) send_word(app[i]);
        send_word(sum);
        wait_chars(9, 400);
        check(text[8*6-1:0] == "KHI16!",                           "T3 'K', program runs: H I 1 6 !");
        check(dut.u_sys.boot_valid === 1'b1,                       "T3 boot ROM set SYS_BOOT.VALID");
        check(dut.u_imem.mem[0] === app[0] && dut.u_imem.mem[n_app-1] === app[n_app-1],
                                                                   "T3 program is in IMEM");
        check(dut.u_dmem.mem[0] === 32'h1234,                      "T3 program wrote DMEM");

        // ---- T4 software reset -> warm boot straight into IMEM ----
        wait_chars(14, 400);
        check(text[8*5-1:0] == "HIA6!",                            "T4 SW reset: runs again without reload (H I A 6 !)");
        check(dut.u_sys.rst_cause[`RC_SW] === 1'b1,                "T4 RST_CAUSE.SW recorded");
        check(n_rx == 14,                                          "T4 no second 'P' (no reload needed)");

        // ---- T5 health ----
        check(dut.core_fault === 1'b0,                             "T5 core never faulted");
        check(dut.apb_err_flags === 3'b000,                        "T5 no APB bridge errors");
        check(safe_state === 1'b0,                                 "T5 SAFE_STATE low");
        check(^{uart_tx, safe_state, dbg} !== 1'bx,                "T5 no X/Z on output pins");

        $display("--------------------------------------------");
        $display("UART text: %0s", text);
        $display("tb_top_boot: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #3_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
