`timescale 1ns/1ps
// =============================================================================
// rv32i_regfile.v -- 31 x 32-bit register file, x0 = 0
// 2 async read ports, 1 sync write port.
// RF_RESET = 0: no reset on x1..x31 (saves area, silicon default)
// RF_RESET = 1: all registers cleared on reset (handy in simulation)
// =============================================================================
module rv32i_regfile #(
    parameter RF_RESET = 0
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire [4:0]  rs1_addr,
    input  wire [4:0]  rs2_addr,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data,
    input  wire        we,
    input  wire [4:0]  rd_addr,
    input  wire [31:0] rd_data
);
    reg [31:0] regs [1:31];

    assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 : regs[rs1_addr];
    assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 : regs[rs2_addr];

    generate
        if (RF_RESET != 0) begin : gen_rf_rst
            integer i;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    for (i = 1; i < 32; i = i + 1) regs[i] <= 32'd0;
                end else if (we && (rd_addr != 5'd0)) begin
                    regs[rd_addr] <= rd_data;
                end
            end
        end else begin : gen_rf_norst
            always @(posedge clk) begin
                if (we && (rd_addr != 5'd0)) regs[rd_addr] <= rd_data;
            end
            wire unused_rst = rst_n;
        end
    endgenerate
endmodule
