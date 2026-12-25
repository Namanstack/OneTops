`timescale 1ns/1ps
// =============================================================================
// rv32i_alu.v -- Execute-stage ALU + separate branch comparator
// Shared adder (ADD/SUB, addresses, targets), barrel shifter, logic, SLT/SLTU.
// enable = 0 forces operands to 0 (operand isolation: no toggling in bubbles).
// =============================================================================
`include "rv32i_defs.vh"
module rv32i_alu (
    input  wire        enable,
    input  wire [3:0]  alu_op,
    input  wire [31:0] alu_a,
    input  wire [31:0] alu_b,
    input  wire [31:0] cmp_rs1,
    input  wire [31:0] cmp_rs2,
    input  wire [2:0]  branch_funct3,
    output reg  [31:0] alu_result,
    output reg         branch_taken
);
    wire [31:0] op_a  = enable ? alu_a : 32'd0;
    wire [31:0] op_b  = enable ? alu_b : 32'd0;
    wire [4:0]  shamt = op_b[4:0];

    wire [31:0] add_sub = (alu_op == `ALU_SUB) ? (op_a - op_b) : (op_a + op_b);
    wire signed [31:0] op_a_s = op_a;
    wire signed [31:0] op_b_s = op_b;

    always @(*) begin
        case (alu_op)
            `ALU_ADD, `ALU_SUB: alu_result = add_sub;
            `ALU_SLL:    alu_result = op_a << shamt;
            `ALU_SLT:    alu_result = {31'd0, (op_a_s < op_b_s)};
            `ALU_SLTU:   alu_result = {31'd0, (op_a < op_b)};
            `ALU_XOR:    alu_result = op_a ^ op_b;
            `ALU_SRL:    alu_result = op_a >> shamt;
            `ALU_SRA:    alu_result = op_a_s >>> shamt;
            `ALU_OR:     alu_result = op_a | op_b;
            `ALU_AND:    alu_result = op_a & op_b;
            `ALU_COPY_B: alu_result = op_b;
            default:     alu_result = 32'd0;
        endcase
    end

    wire [31:0] c1 = enable ? cmp_rs1 : 32'd0;
    wire [31:0] c2 = enable ? cmp_rs2 : 32'd0;
    wire signed [31:0] c1_s = c1;
    wire signed [31:0] c2_s = c2;
    wire cmp_eq  = (c1 == c2);
    wire cmp_lt  = (c1_s < c2_s);
    wire cmp_ltu = (c1 < c2);

    always @(*) begin
        case (branch_funct3)
            3'b000:  branch_taken =  cmp_eq;    // BEQ
            3'b001:  branch_taken = ~cmp_eq;    // BNE
            3'b100:  branch_taken =  cmp_lt;    // BLT
            3'b101:  branch_taken = ~cmp_lt;    // BGE
            3'b110:  branch_taken =  cmp_ltu;   // BLTU
            3'b111:  branch_taken = ~cmp_ltu;   // BGEU
            default: branch_taken = 1'b0;
        endcase
    end
endmodule
