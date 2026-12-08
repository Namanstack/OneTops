`timescale 1ns/1ps
// =============================================================================
// pgv_mems.v -- Boot ROM, IMEM, DMEM behavioural models (v1.2 sections 4-5)
// Owner: Vijaykumar (wrappers).   Status: SIM MODELS
// For tape-out, replace the arrays with SCL/VSI SRAM macros inside these
// same modules (ports stay). All reads are synchronous, 1-cycle latency.
// =============================================================================
`include "pgv_defines.vh"

// ---------------- Boot ROM: 2 read ports (fetch + data) ----------------
// Content: sw/boot/boot.hex (one 32-bit word per line).
// For synthesis, a script turns boot.hex into a case-statement ROM.
module pgv_boot_rom #(
    parameter WORDS = `PGV_ROM_BYTES / 4,
    parameter HEX   = "boot.hex"
)(
    input  wire        clk,
    input  wire        a_en,  input wire [31:0] a_addr, output reg [31:0] a_rdata,
    input  wire        b_en,  input wire [31:0] b_addr, output reg [31:0] b_rdata
);
    localparam AW = $clog2(WORDS);
    reg [31:0] mem [0:WORDS-1];
    integer i;
    initial begin
        for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'h0000_0013;   // NOP
        $readmemh(HEX, mem);
    end
    always @(posedge clk) begin
        if (a_en) a_rdata <= mem[a_addr[AW+1:2]];
        if (b_en) b_rdata <= mem[b_addr[AW+1:2]];
    end
endmodule

// ---------------- IMEM: fetch read port + data word read/write port --------
// If the SCL macro is single-port, add a fetch/data mux with a fetch stall here.
module pgv_imem #(
    parameter WORDS = `PGV_IMEM_BYTES / 4
)(
    input  wire        clk,
    input  wire        a_en,  input wire [31:0] a_addr, output reg [31:0] a_rdata,
    input  wire        b_en,  input wire b_we, input wire [31:0] b_addr,
    input  wire [31:0] b_wdata, output reg [31:0] b_rdata
);
    localparam AW = $clog2(WORDS);
    reg [31:0] mem [0:WORDS-1];
    always @(posedge clk) begin
        if (a_en) a_rdata <= mem[a_addr[AW+1:2]];
        if (b_en) begin
            if (b_we) mem[b_addr[AW+1:2]] <= b_wdata;
            b_rdata <= mem[b_addr[AW+1:2]];
        end
    end
endmodule

// ---------------- DMEM: one port with byte enables ----------------
module pgv_dmem #(
    parameter WORDS = `PGV_DMEM_BYTES / 4
)(
    input  wire        clk,
    input  wire        en, input wire we, input wire [3:0] be,
    input  wire [31:0] addr, input wire [31:0] wdata, output reg [31:0] rdata
);
    localparam AW = $clog2(WORDS);
    reg [31:0] mem [0:WORDS-1];
    wire [AW-1:0] w = addr[AW+1:2];
    always @(posedge clk) if (en) begin
        if (we) begin
            if (be[0]) mem[w][7:0]   <= wdata[7:0];
            if (be[1]) mem[w][15:8]  <= wdata[15:8];
            if (be[2]) mem[w][23:16] <= wdata[23:16];
            if (be[3]) mem[w][31:24] <= wdata[31:24];
        end
        rdata <= mem[w];
    end
endmodule
