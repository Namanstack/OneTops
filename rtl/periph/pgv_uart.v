`timescale 1ns/1ps
// =============================================================================
// pgv_uart.v -- UART, 8N1, word-only registers (v1.2 section 8)
// Owner: Sanskriti.   Status: STUB (ports frozen)
//
// TODO(owner):
//   [ ] Registers: DATA (TX write / RX read), STATUS (TX_BUSY, RX_VALID, errors),
//       BAUD divisor (reset value = boot baud rate)
//   [ ] uart_busy = TX shifting OR RX frame in progress (to PMU)
//   [ ] Word-only: be != 4'hF -> err
//   [ ] tb/tb_uart.v with a UART model (loopback)
// =============================================================================
`include "pgv_defines.vh"
module pgv_uart (
    input  wire        clk_per,
    input  wire        rst_sys_n,
    // DBUS slave
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  be,
    input  wire [7:0]  addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output wire [31:0] rdata,
    output wire        err,
    // Pins
    input  wire        uart_rx,
    output wire        uart_tx,
    // To PMU (top syncs to clk_aon)
    output wire        uart_busy
);
    // ----------------------- STUB BODY -----------------------
    always @(posedge clk_per or negedge rst_sys_n)
        if (!rst_sys_n) ready <= 1'b0;
        else            ready <= req & ~ready;
    assign rdata     = 32'h0;
    assign err       = 1'b0;
    assign uart_tx   = 1'b1;     // idle high
    assign uart_busy = 1'b0;
endmodule
