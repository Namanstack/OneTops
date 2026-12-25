// =============================================================================
// tb_uart.v -- self-checking testbench for pgv_uart.v
// Includes a UART line model (send / receive bytes on the pins) + loopback.
// Run from sim/:   sh run_uart.sh   (or run_uart.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_uart;
    localparam DIV = 16;                       // clk_per cycles per bit (fast sim)
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    localparam BIT = DIV * 10;                 // ns per bit

    reg         req = 0, we = 0;
    reg  [3:0]  be = 4'hF;
    reg  [7:0]  addr = 0;
    reg  [31:0] wdata = 0;
    wire        ready, err, uart_tx, uart_busy;
    wire [31:0] rdata;
    reg         line_rx = 1, loop = 0;
    wire        uart_rx = loop ? uart_tx : line_rx;

    pgv_uart #(.BAUD_DIV(DIV)) dut (.clk_per(clk), .rst_sys_n(rst_n),
        .req(req), .we(we), .be(be), .addr(addr), .wdata(wdata),
        .ready(ready), .rdata(rdata), .err(err),
        .uart_rx(uart_rx), .uart_tx(uart_tx), .uart_busy(uart_busy));

    localparam DATA = 8'h00, STAT = 8'h04, BAUD = 8'h08;

    integer pass = 0, fail = 0;
    task check(input cond, input [8*52-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask

    // ---- DBUS master: hold req until ready ----
    reg        last_err;
    reg [31:0] last_rd;
    task bus(input w, input [7:0] a, input [31:0] d, input [3:0] b);
        begin
            @(posedge clk); #1 req = 1; we = w; addr = a; wdata = d; be = b;
            @(posedge clk); while (!ready) @(posedge clk);
            last_err = err; last_rd = rdata;
            #1 req = 0; we = 0; be = 4'hF;
        end
    endtask
    task wr(input [7:0] a, input [31:0] d); bus(1, a, d, 4'hF); endtask
    task rd(input [7:0] a); bus(0, a, 0, 4'hF); endtask

    // ---- line model: send a byte into uart_rx ----
    task send_byte(input [7:0] b, input good_stop);
        integer i;
        begin
            line_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin line_rx = b[i]; #(BIT); end
            line_rx = good_stop; #(BIT);
            line_rx = 1; #(BIT);
        end
    endtask
    // ---- line model: receive a byte from uart_tx ----
    reg [7:0] got; reg got_stop;
    task recv_byte;
        integer i;
        begin
            @(negedge uart_tx);
            #(BIT/2);                          // middle of start bit
            #(BIT);
            for (i = 0; i < 8; i = i + 1) begin got[i] = uart_tx; #(BIT); end
            got_stop = uart_tx;
        end
    endtask

    integer t0;
    initial begin
        $dumpfile("tb_uart.vcd"); $dumpvars(0, tb_uart);
        #22 rst_n = 1; #50;

        // T1 reset state
        check(uart_tx === 1'b1 && uart_busy === 1'b0,          "T1 TX idle high, not busy");
        rd(BAUD); check(last_rd == DIV && !last_err,            "T1 BAUD = reset value");

        // T2 transmit
        fork
            wr(DATA, 32'hA5);
            recv_byte;
        join
        check(got == 8'hA5 && got_stop == 1'b1,                 "T2 TX sends 0xA5, 8N1");

        // T3 TX timing = 10 bits
        wait (!uart_busy);                       // T2 frame still in its stop bit
        fork wr(DATA, 32'h00); begin @(negedge uart_tx); t0 = $time; wait (!uart_busy); end join
        check(($time - t0) >= 10*BIT - 20 && ($time - t0) <= 10*BIT + 20, "T3 frame takes 10 bit times");

        // T4 TX_BUSY + TX_LOST
        wr(DATA, 32'h11); rd(STAT);
        check(last_rd[0] == 1'b1 && uart_busy,                  "T4 TX_BUSY + uart_busy while sending");
        wr(DATA, 32'h22); rd(STAT);
        check(last_rd[4] == 1'b1,                               "T4 write while busy -> TX_LOST");
        wait (!uart_busy); wr(STAT, 32'h10); rd(STAT);
        check(last_rd[4] == 1'b0,                               "T4 TX_LOST cleared by W1C");

        // T5 receive
        send_byte(8'h3C, 1);
        rd(STAT); check(last_rd[1] == 1'b1,                     "T5 RX_VALID after a byte");
        rd(DATA); check(last_rd[7:0] == 8'h3C && last_rd[8],    "T5 RX data = 0x3C");
        rd(STAT); check(last_rd[1] == 1'b0,                     "T5 reading DATA clears RX_VALID");

        // T6 overrun
        send_byte(8'h01, 1); send_byte(8'h02, 1);
        rd(STAT); check(last_rd[2] == 1'b1,                     "T6 second byte unread -> RX_OVERRUN");
        rd(DATA); check(last_rd[7:0] == 8'h02,                  "T6 newest byte kept");
        wr(STAT, 32'h04); rd(STAT); check(last_rd[2] == 1'b0,   "T6 RX_OVERRUN W1C");

        // T7 frame error
        send_byte(8'h77, 0);
        rd(STAT); check(last_rd[3] == 1'b1 && last_rd[1] == 1'b0, "T7 bad stop bit -> FRAME_ERR, byte dropped");
        wr(STAT, 32'h08);

        // T8 glitch is not a start bit
        line_rx = 0; #(BIT/4); line_rx = 1; #(2*BIT);
        rd(STAT); check(last_rd[1] == 1'b0 && last_rd[3] == 1'b0 && !uart_busy, "T8 short glitch ignored");

        // T9 loopback, all bytes 0..255 sample
        loop = 1;
        begin : lb
            integer k, bad; bad = 0;
            for (k = 0; k < 256; k = k + 37) begin
                wr(DATA, k); wait (!uart_busy); #(BIT);
                rd(DATA); if (last_rd[8:0] !== {1'b1, k[7:0]}) bad = bad + 1;
            end
            check(bad == 0,                                     "T9 loopback TX -> RX, 7 bytes");
        end
        loop = 0;

        // T10 change baud
        wr(BAUD, 32); rd(BAUD); check(last_rd == 32,            "T10 BAUD write");
        fork wr(DATA, 32'h5A); begin @(negedge uart_tx); t0 = $time; wait (uart_busy == 0); end join
        check(($time - t0) >= 2*10*BIT - 40,                    "T10 new baud: frame twice as long");
        wr(BAUD, 1); rd(BAUD); check(last_rd == 4,              "T10 BAUD < 4 saturates to 4");
        wr(BAUD, DIV);

        // T11 word-only + bad address
        bus(1, DATA, 32'h41, 4'h1); check(last_err === 1'b1,    "T11 byte write -> err");
        bus(0, STAT, 0, 4'h3);      check(last_err === 1'b1,    "T11 half read -> err");
        rd(8'h0C);                   check(last_err === 1'b1,    "T11 offset 0x0C -> err");
        rd(STAT);                    check(last_err === 1'b0,    "T11 good access -> no err");

        $display("--------------------------------------------");
        $display("tb_uart: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #20_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
