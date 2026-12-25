// =============================================================================
// rv32i_defs.vh -- core-internal constants (opcodes, ALU ops, CSR addresses)
// Fault cause codes are NOT here: they come from pgv_defines.vh (shared with SYS).
// =============================================================================
`ifndef RV32I_DEFS_VH
`define RV32I_DEFS_VH

// ---- RV32I opcodes [6:0] ----
`define OPC_LUI       7'b0110111
`define OPC_AUIPC     7'b0010111
`define OPC_JAL       7'b1101111
`define OPC_JALR      7'b1100111
`define OPC_BRANCH    7'b1100011
`define OPC_LOAD      7'b0000011
`define OPC_STORE     7'b0100011
`define OPC_OP_IMM    7'b0010011
`define OPC_OP        7'b0110011
`define OPC_MISC_MEM  7'b0001111
`define OPC_SYSTEM    7'b1110011

// ---- ALU operations [3:0] ----
`define ALU_ADD     4'd0
`define ALU_SUB     4'd1
`define ALU_SLL     4'd2
`define ALU_SLT     4'd3
`define ALU_SLTU    4'd4
`define ALU_XOR     4'd5
`define ALU_SRL     4'd6
`define ALU_SRA     4'd7
`define ALU_OR      4'd8
`define ALU_AND     4'd9
`define ALU_COPY_B  4'd10

// ---- CSR addresses (all READ-ONLY in this core) ----
`define CSR_MISA        12'h301
`define CSR_MFAULTCAUSE 12'h7C0   // custom: last fault cause (pgv FAULT_* code)
`define CSR_MFAULTPC    12'h7C1   // custom: PC of the faulting instruction
`define CSR_MCYCLE      12'hB00
`define CSR_MINSTRET    12'hB02
`define CSR_MCYCLEH     12'hB80
`define CSR_MINSTRETH   12'hB82
`define CSR_CYCLE       12'hC00
`define CSR_INSTRET     12'hC02
`define CSR_CYCLEH      12'hC80
`define CSR_INSTRETH    12'hC82
`define CSR_MVENDORID   12'hF11
`define CSR_MARCHID     12'hF12
`define CSR_MIMPID      12'hF13
`define CSR_MHARTID     12'hF14

`endif
