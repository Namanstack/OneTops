`timescale 1ns/1ps
// =============================================================================
// pgv_bus.v -- instruction + data bus decoder (v1.2 section 4)
// Owner: Vijaykumar.   Status: COMPLETE (first version, needs its own tb)
//
// ---------------- FROZEN BUS PROTOCOL (core team: CONFIRM) ----------------
// IBUS (pipelined, fixed latency 1, never stalls):
//   cycle N  : ibus_req=1, ibus_addr
//   cycle N+1: ibus_rvalid=1, ibus_rdata (or ibus_err=1 for unmapped/misaligned)
//   Core must not fetch while halt_req is active (imem_en = req).
// DBUS (request / ready handshake):
//   Master holds req, we, be, addr, wdata STABLE until ready=1.
//   In the ready cycle rdata/err are valid. Next cycle master may start a
//   new request. Memories answer in 1 cycle; APB bridge and UART take longer.
//   be: byte enables (LB/SB etc). Word-only targets reject be != 4'hF.
// -----------------------------------------------------------------------------
// DBUS map: ROM (read) | IMEM (word R/W) | DMEM | APB 0x4000_0xxx | UART 0x4000_10xx
//           anything else -> err (core goes to FAULT_HALT with FAULT_BUS_ERR)
// =============================================================================
`include "pgv_defines.vh"
module pgv_bus (
    input  wire        clk,            // clk_mem
    input  wire        rst_n,          // rst_sys_n

    // IBUS from core
    input  wire        ibus_req,
    input  wire [31:0] ibus_addr,
    output reg  [31:0] ibus_rdata,
    output wire        ibus_rvalid,
    output wire        ibus_err,

    // DBUS from core
    input  wire        dbus_req,
    input  wire        dbus_we,
    input  wire [3:0]  dbus_be,
    input  wire [31:0] dbus_addr,
    input  wire [31:0] dbus_wdata,
    output reg  [31:0] dbus_rdata,
    output wire        dbus_ready,
    output wire        dbus_err,

    // Boot ROM
    output wire        rom_a_en,  output wire [31:0] rom_a_addr, input wire [31:0] rom_a_rdata,
    output wire        rom_b_en,  output wire [31:0] rom_b_addr, input wire [31:0] rom_b_rdata,
    // IMEM
    output wire        imem_a_en, output wire [31:0] imem_a_addr, input wire [31:0] imem_a_rdata,
    output wire        imem_b_en, output wire imem_b_we, output wire [31:0] imem_b_addr,
    output wire [31:0] imem_b_wdata, input wire [31:0] imem_b_rdata,
    // DMEM
    output wire        dmem_en, output wire dmem_we, output wire [3:0] dmem_be,
    output wire [31:0] dmem_addr, output wire [31:0] dmem_wdata, input wire [31:0] dmem_rdata,
    // Slaves with ready: APB bridge, UART (same DBUS protocol)
    output wire        apb_req,  input wire apb_ready,  input wire [31:0] apb_rdata,  input wire apb_err,
    output wire        uart_req, input wire uart_ready, input wire [31:0] uart_rdata, input wire uart_err
);
    // ======================= IBUS =======================
    wire i_rom  = (ibus_addr[31:16] == 16'h0000) && (ibus_addr[15:0] < `PGV_ROM_BYTES);
    wire i_imem = (ibus_addr[31:16] == 16'h0001) && (ibus_addr[15:0] < `PGV_IMEM_BYTES);
    wire i_bad  = ~(i_rom | i_imem) | (ibus_addr[1:0] != 2'b00);

    assign rom_a_en    = ibus_req & i_rom  & ~i_bad;
    assign rom_a_addr  = ibus_addr;
    assign imem_a_en   = ibus_req & i_imem & ~i_bad;
    assign imem_a_addr = ibus_addr - `PGV_IMEM_BASE;

    reg i_v, i_sel_rom, i_e;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin i_v <= 1'b0; i_sel_rom <= 1'b0; i_e <= 1'b0; end
        else begin
            i_v       <= ibus_req;
            i_sel_rom <= i_rom;
            i_e       <= ibus_req & i_bad;
        end
    end
    assign ibus_rvalid = i_v;
    assign ibus_err    = i_e;
    always @(*) ibus_rdata = i_sel_rom ? rom_a_rdata : imem_a_rdata;

    // ======================= DBUS =======================
    localparam T_ROM = 3'd0, T_IMEM = 3'd1, T_DMEM = 3'd2, T_APB = 3'd3, T_UART = 3'd4, T_ERR = 3'd5;
    wire [31:0] a = dbus_addr;
    wire d_rom  = (a[31:16] == 16'h0000) && (a[15:0] < `PGV_ROM_BYTES);
    wire d_imem = (a[31:16] == 16'h0001) && (a[15:0] < `PGV_IMEM_BYTES);
    wire d_dmem = (a[31:16] == 16'h2000) && (a[15:0] < `PGV_DMEM_BYTES);
    wire d_apb  = (a[31:12] == 20'h40000);
    wire d_uart = (a[31:8]  == 24'h400010);
    wire word   = (dbus_be == 4'hF) && (a[1:0] == 2'b00);

    reg [2:0] tgt;
    always @(*) begin
        if      (d_rom  && !dbus_we && word) tgt = T_ROM;
        else if (d_imem && word)             tgt = T_IMEM;
        else if (d_dmem)                     tgt = T_DMEM;
        else if (d_apb)                      tgt = T_APB;    // bridge checks sub-word
        else if (d_uart)                     tgt = T_UART;
        else                                 tgt = T_ERR;
    end

    wire one_cyc = (tgt == T_ROM) | (tgt == T_IMEM) | (tgt == T_DMEM) | (tgt == T_ERR);
    reg       d_pend;
    reg [2:0] d_tq;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin d_pend <= 1'b0; d_tq <= T_ERR; end
        else begin
            d_pend <= dbus_req & one_cyc & ~d_pend;
            d_tq   <= tgt;
        end
    end
    wire issue = dbus_req & ~d_pend;

    assign rom_b_en     = issue & (tgt == T_ROM);
    assign rom_b_addr   = a;
    assign imem_b_en    = issue & (tgt == T_IMEM);
    assign imem_b_we    = dbus_we;
    assign imem_b_addr  = a - `PGV_IMEM_BASE;
    assign imem_b_wdata = dbus_wdata;
    assign dmem_en      = issue & (tgt == T_DMEM);
    assign dmem_we      = dbus_we;
    assign dmem_be      = dbus_be;
    assign dmem_addr    = a - `PGV_DMEM_BASE;
    assign dmem_wdata   = dbus_wdata;
    assign apb_req      = dbus_req & (tgt == T_APB);
    assign uart_req     = dbus_req & (tgt == T_UART);

    assign dbus_ready = d_pend | (apb_req & apb_ready) | (uart_req & uart_ready);
    assign dbus_err   = (d_pend & (d_tq == T_ERR)) | (apb_req & apb_ready & apb_err) |
                        (uart_req & uart_ready & uart_err);
    always @(*) begin
        if (apb_req)       dbus_rdata = apb_rdata;
        else if (uart_req) dbus_rdata = uart_rdata;
        else case (d_tq)
            T_ROM:   dbus_rdata = rom_b_rdata;
            T_IMEM:  dbus_rdata = imem_b_rdata;
            T_DMEM:  dbus_rdata = dmem_rdata;
            default: dbus_rdata = 32'h0;
        endcase
    end
endmodule
