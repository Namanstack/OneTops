`timescale 1ns/1ps
// =============================================================================
// rv32i_csr.v -- read-only CSR block (replaces the optional M-mode trap unit)
//   cycle / mcycle (+h)      64-bit clock counter (counts clk_cpu cycles)
//   instret / minstret (+h)  64-bit retired-instruction counter
//   misa                     RV32I
//   mvendorid/marchid/mimpid/mhartid = 0
//   mfaultcause (0x7C0)      pgv FAULT_* code of the last fault
//   mfaultpc    (0x7C1)      PC of the last faulting instruction
// Unknown address -> csr_illegal (core faults with FAULT_ILLEGAL).
// =============================================================================
`include "pgv_defines.vh"
`include "rv32i_defs.vh"
module rv32i_csr (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        retire,          // one instruction retired this cycle
    input  wire        fault_set,       // fault being latched this cycle
    input  wire [2:0]  fault_cause,
    input  wire [31:0] fault_pc,
    input  wire [11:0] csr_addr,
    output reg  [31:0] csr_rdata,
    output reg         csr_illegal
);
    reg [63:0] mcycle, minstret;
    reg [2:0]  mfaultcause;
    reg [31:0] mfaultpc;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mcycle <= 64'd0; minstret <= 64'd0;
            mfaultcause <= `FAULT_NONE; mfaultpc <= 32'd0;
        end else begin
            mcycle <= mcycle + 64'd1;
            if (retire) minstret <= minstret + 64'd1;
            if (fault_set) begin
                mfaultcause <= fault_cause;
                mfaultpc    <= fault_pc;
            end
        end
    end

    always @(*) begin
        csr_illegal = 1'b0;
        case (csr_addr)
            `CSR_MCYCLE,   `CSR_CYCLE:    csr_rdata = mcycle[31:0];
            `CSR_MCYCLEH,  `CSR_CYCLEH:   csr_rdata = mcycle[63:32];
            `CSR_MINSTRET, `CSR_INSTRET:  csr_rdata = minstret[31:0];
            `CSR_MINSTRETH,`CSR_INSTRETH: csr_rdata = minstret[63:32];
            `CSR_MISA:                    csr_rdata = 32'h4000_0100;   // MXL=1, I
            `CSR_MVENDORID, `CSR_MARCHID,
            `CSR_MIMPID,    `CSR_MHARTID: csr_rdata = 32'd0;
            `CSR_MFAULTCAUSE:             csr_rdata = {29'd0, mfaultcause};
            `CSR_MFAULTPC:                csr_rdata = mfaultpc;
            default: begin                csr_rdata = 32'd0; csr_illegal = 1'b1; end
        endcase
    end
endmodule
