`timescale 1ns/1ps
// =============================================================================
// rv32i_decoder.v -- combinational decoder + immediate generator
// All 40 RV32I base instructions + read-only CSR access (CSRRS/CSRRC with
// rs1/uimm = 0, i.e. "csrr"). FENCE/FENCE.I-style MISC_MEM funct3=000 = NOP.
// ECALL / EBREAK are flagged (core turns them into a fault).
// Anything else (MRET, WFI, CSR writes, bad encodings) -> illegal_instr.
// =============================================================================
`include "rv32i_defs.vh"
module rv32i_decoder (
    input  wire [31:0] instr,
    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [4:0]  rd,
    output wire [2:0]  funct3,
    output wire [11:0] csr_addr,
    output reg  [31:0] imm,
    output reg  [3:0]  alu_op,
    output reg         alu_src_a_pc,
    output reg         alu_src_b_imm,
    output reg         rf_we,
    output reg         is_load,
    output reg         is_store,
    output reg         is_branch,
    output reg         is_jal,
    output reg         is_jalr,
    output reg         is_ecall,
    output reg         is_ebreak,
    output reg         is_csr,          // CSR read (write attempts are illegal)
    output reg         illegal_instr
);
    wire [6:0] opcode = instr[6:0];
    wire [6:0] funct7 = instr[31:25];

    assign rs1      = instr[19:15];
    assign rs2      = instr[24:20];
    assign rd       = instr[11:7];
    assign funct3   = instr[14:12];
    assign csr_addr = instr[31:20];

    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'd0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    always @(*) begin
        imm = 32'd0;          alu_op = `ALU_ADD;
        alu_src_a_pc = 1'b0;  alu_src_b_imm = 1'b0;  rf_we = 1'b0;
        is_load = 1'b0;  is_store = 1'b0;  is_branch = 1'b0;
        is_jal = 1'b0;   is_jalr = 1'b0;   is_ecall = 1'b0;  is_ebreak = 1'b0;
        is_csr = 1'b0;   illegal_instr = 1'b0;

        case (opcode)
            `OPC_LUI: begin
                imm = imm_u; alu_op = `ALU_COPY_B; alu_src_b_imm = 1'b1; rf_we = 1'b1;
            end
            `OPC_AUIPC: begin
                imm = imm_u; alu_src_a_pc = 1'b1; alu_src_b_imm = 1'b1; rf_we = 1'b1;
            end
            `OPC_JAL: begin
                imm = imm_j; alu_src_a_pc = 1'b1; alu_src_b_imm = 1'b1; rf_we = 1'b1; is_jal = 1'b1;
            end
            `OPC_JALR: begin
                if (funct3 == 3'b000) begin
                    imm = imm_i; alu_src_b_imm = 1'b1; rf_we = 1'b1; is_jalr = 1'b1;
                end else illegal_instr = 1'b1;
            end
            `OPC_BRANCH: begin
                imm = imm_b; alu_src_a_pc = 1'b1; alu_src_b_imm = 1'b1;
                case (funct3)
                    3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111: is_branch = 1'b1;
                    default: illegal_instr = 1'b1;
                endcase
            end
            `OPC_LOAD: begin
                imm = imm_i; alu_src_b_imm = 1'b1;
                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: begin is_load = 1'b1; rf_we = 1'b1; end
                    default: illegal_instr = 1'b1;
                endcase
            end
            `OPC_STORE: begin
                imm = imm_s; alu_src_b_imm = 1'b1;
                case (funct3)
                    3'b000, 3'b001, 3'b010: is_store = 1'b1;
                    default: illegal_instr = 1'b1;
                endcase
            end
            `OPC_OP_IMM: begin
                imm = imm_i; alu_src_b_imm = 1'b1; rf_we = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b110: alu_op = `ALU_OR;
                    3'b111: alu_op = `ALU_AND;
                    3'b001: if (funct7 == 7'b0000000) alu_op = `ALU_SLL;
                            else begin illegal_instr = 1'b1; rf_we = 1'b0; end
                    3'b101: if (funct7 == 7'b0000000) alu_op = `ALU_SRL;
                            else if (funct7 == 7'b0100000) alu_op = `ALU_SRA;
                            else begin illegal_instr = 1'b1; rf_we = 1'b0; end
                    default: begin illegal_instr = 1'b1; rf_we = 1'b0; end
                endcase
            end
            `OPC_OP: begin
                rf_we = 1'b1;
                case ({funct7, funct3})
                    {7'b0000000, 3'b000}: alu_op = `ALU_ADD;
                    {7'b0100000, 3'b000}: alu_op = `ALU_SUB;
                    {7'b0000000, 3'b001}: alu_op = `ALU_SLL;
                    {7'b0000000, 3'b010}: alu_op = `ALU_SLT;
                    {7'b0000000, 3'b011}: alu_op = `ALU_SLTU;
                    {7'b0000000, 3'b100}: alu_op = `ALU_XOR;
                    {7'b0000000, 3'b101}: alu_op = `ALU_SRL;
                    {7'b0100000, 3'b101}: alu_op = `ALU_SRA;
                    {7'b0000000, 3'b110}: alu_op = `ALU_OR;
                    {7'b0000000, 3'b111}: alu_op = `ALU_AND;
                    default: begin illegal_instr = 1'b1; rf_we = 1'b0; end
                endcase
            end
            `OPC_MISC_MEM: begin
                // FENCE (000) = NOP on this single-master in-order core
                if (funct3 != 3'b000) illegal_instr = 1'b1;
            end
            `OPC_SYSTEM: begin
                if (funct3 == 3'b000) begin
                    if      (instr == 32'h0000_0073) is_ecall  = 1'b1;
                    else if (instr == 32'h0010_0073) is_ebreak = 1'b1;
                    else                             illegal_instr = 1'b1;   // MRET, WFI, ...
                end else if ((funct3 == 3'b010 || funct3 == 3'b011 ||       // CSRRS / CSRRC
                              funct3 == 3'b110 || funct3 == 3'b111) &&      // CSRRSI / CSRRCI
                             (rs1 == 5'd0)) begin                            // rs1/uimm = 0: read only
                    is_csr = 1'b1; rf_we = 1'b1;
                end else begin
                    illegal_instr = 1'b1;        // CSRRW/CSRRWI or any CSR write attempt
                end
            end
            default: illegal_instr = 1'b1;
        endcase
    end
endmodule
