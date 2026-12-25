`timescale 1ns/1ps
// =============================================================================
// pgv_uart.v -- UART, 8N1, word-only registers (v1.2 section 8)
// Status: COMPLETE v1 (tb/tb_uart.v passes). Ports frozen.
//
// 8 data bits, no parity, 1 stop bit, LSB first. No FIFOs (1-byte RX buffer).
// Bit time = BAUD.DIV clk_per cycles (reset value = parameter BAUD_DIV).
//
// Registers (word access only; be != 4'hF or misaligned or unknown -> err):
//  0x00 UART_DATA    write [7:0]: send byte (ignored + TX_LOST if TX_BUSY)
//                    read  [7:0]: received byte, [8] = it was valid.
//                    Reading DATA clears RX_VALID.
//  0x04 UART_STATUS  [0] TX_BUSY (RO)  [1] RX_VALID (RO)
//                    [2] RX_OVERRUN (W1C)  [3] FRAME_ERR (W1C)  [4] TX_LOST (W1C)
//  0x08 UART_BAUD    [15:0] DIV = clk_per cycles per bit (RW, min 4)
//
// uart_busy (to PMU) = TX shifting OR an RX frame in progress.
// Bus timing: ready is a 1-cycle pulse one clock after req (like the stub).
// =============================================================================
`include "pgv_defines.vh"
module pgv_uart #(
    parameter [15:0] BAUD_DIV = 16'd868        // e.g. 100 MHz / 115200
)(
    input  wire        clk_per,
    input  wire        rst_sys_n,
    // DBUS slave
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  be,
    input  wire [7:0]  addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output reg  [31:0] rdata,
    output wire        err,
    // Pins
    input  wire        uart_rx,
    output reg         uart_tx,
    // To PMU (top syncs to clk_aon)
    output wire        uart_busy
);
    // ---------------- bus ----------------
    always @(posedge clk_per or negedge rst_sys_n)
        if (!rst_sys_n) ready <= 1'b0;
        else            ready <= req & ~ready;

    wire acc      = req & ready;                      // access completes this cycle
    wire bad      = (be != 4'hF) | (addr[1:0] != 2'b00) | (addr[7:2] > 6'd2);
    wire do_wr    = acc & we & ~bad;
    wire do_rd    = acc & ~we & ~bad;
    assign err    = acc & bad;

    // ---------------- registers ----------------
    reg [15:0] div;
    reg        rx_valid, rx_overrun, frame_err, tx_lost;
    reg [7:0]  rx_byte;

    // ---------------- TX ----------------
    reg        tx_busy;
    reg [9:0]  tx_shift;                // {stop, data[7:0], start}
    reg [3:0]  tx_bits;
    reg [15:0] tx_cnt;

    wire tx_start = do_wr & (addr[7:2] == 6'd0) & ~tx_busy;

    always @(posedge clk_per or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            tx_busy <= 1'b0; tx_shift <= 10'h3FF; tx_bits <= 4'd0; tx_cnt <= 16'd0;
            uart_tx <= 1'b1;
        end else if (tx_start) begin
            tx_busy  <= 1'b1;
            tx_shift <= {1'b1, wdata[7:0], 1'b0};
            tx_bits  <= 4'd10;
            tx_cnt   <= 16'd0;
            uart_tx  <= 1'b0;                          // start bit now
        end else if (tx_busy) begin
            if (tx_cnt >= div - 16'd1) begin
                tx_cnt <= 16'd0;
                if (tx_bits == 4'd1) begin
                    tx_busy <= 1'b0; uart_tx <= 1'b1;  // stop bit done
                end else begin
                    tx_shift <= {1'b1, tx_shift[9:1]};
                    uart_tx  <= tx_shift[1];
                end
                tx_bits <= tx_bits - 4'd1;
            end else begin
                tx_cnt <= tx_cnt + 16'd1;
            end
        end
    end

    // ---------------- RX ----------------
    reg [1:0]  rx_sync;                 // 2-FF synchronizer (pin is async)
    wire       rx = rx_sync[1];
    reg        rx_busy;
    reg [3:0]  rx_bits;                 // 0 = start bit check, 1..8 data, 9 stop
    reg [15:0] rx_cnt;
    reg [7:0]  rx_shift;
    reg        rx_done, rx_ferr;

    always @(posedge clk_per or negedge rst_sys_n) begin
        if (!rst_sys_n) rx_sync <= 2'b11;
        else            rx_sync <= {rx_sync[0], uart_rx};
    end

    always @(posedge clk_per or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            rx_busy <= 1'b0; rx_bits <= 4'd0; rx_cnt <= 16'd0; rx_shift <= 8'd0;
            rx_done <= 1'b0; rx_ferr <= 1'b0;
        end else begin
            rx_done <= 1'b0; rx_ferr <= 1'b0;
            if (!rx_busy) begin
                if (!rx) begin                         // start bit edge
                    rx_busy <= 1'b1; rx_bits <= 4'd0; rx_cnt <= 16'd0;
                end
            end else begin
                // sample at mid-bit: half a bit for the start bit, then full bits
                if (rx_cnt >= ((rx_bits == 4'd0) ? (div >> 1) : div) - 16'd1) begin
                    rx_cnt <= 16'd0;
                    if (rx_bits == 4'd0) begin
                        if (rx) rx_busy <= 1'b0;       // glitch, not a start bit
                        else    rx_bits <= 4'd1;
                    end else if (rx_bits <= 4'd8) begin
                        rx_shift <= {rx, rx_shift[7:1]};
                        rx_bits  <= rx_bits + 4'd1;
                    end else begin                     // stop bit
                        rx_busy <= 1'b0;
                        if (rx) rx_done <= 1'b1;
                        else    rx_ferr <= 1'b1;
                    end
                end else begin
                    rx_cnt <= rx_cnt + 16'd1;
                end
            end
        end
    end

    // ---------------- status + baud ----------------
    wire st_w1c   = do_wr & (addr[7:2] == 6'd1);
    wire data_rd  = do_rd & (addr[7:2] == 6'd0);

    always @(posedge clk_per or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            div <= (BAUD_DIV < 16'd4) ? 16'd4 : BAUD_DIV;
            rx_valid <= 1'b0; rx_overrun <= 1'b0; frame_err <= 1'b0; tx_lost <= 1'b0;
            rx_byte <= 8'd0;
        end else begin
            if (do_wr && addr[7:2] == 6'd2) div <= (wdata[15:0] < 16'd4) ? 16'd4 : wdata[15:0];
            // W1C first, new events win
            if (st_w1c && wdata[2]) rx_overrun <= 1'b0;
            if (st_w1c && wdata[3]) frame_err  <= 1'b0;
            if (st_w1c && wdata[4]) tx_lost    <= 1'b0;
            if (data_rd) rx_valid <= 1'b0;
            if (do_wr && addr[7:2] == 6'd0 && tx_busy) tx_lost <= 1'b1;
            if (rx_ferr) frame_err <= 1'b1;
            if (rx_done) begin
                rx_byte  <= rx_shift;
                rx_valid <= 1'b1;
                if (rx_valid && !data_rd) rx_overrun <= 1'b1;
            end
        end
    end

    // ---------------- read data (valid in the ready cycle) ----------------
    always @(*) begin
        rdata = 32'h0;
        if (do_rd) case (addr[7:2])
            6'd0: rdata = {23'h0, rx_valid, rx_byte};
            6'd1: rdata = {27'h0, tx_lost, frame_err, rx_overrun, rx_valid, tx_busy};
            6'd2: rdata = {16'h0, div};
            default: rdata = 32'h0;
        endcase
    end

    assign uart_busy = tx_busy | rx_busy;
endmodule
