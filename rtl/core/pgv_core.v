`timescale 1ns/1ps
// =============================================================================
// pgv_core.v -- RV32I 3-stage core (v1.2 section 5)   F | D | X
// Status: COMPLETE v1 (tb/tb_core.v passes). Ports frozen.
//
// Pipeline idea (kept from the original rv32i_core design):
//   F  PC register drives IBUS (fixed latency 1: data arrives next cycle).
//   D  instruction = IBUS data or the 32-bit skid register (holds the
//      instruction while D is stalled, because the memory output may change).
//      Decode + register read + 1-level X->D bypass.
//   X  ALU, branch compare, LSU (DBUS req/ready), CSR read, writeback.
//      Branches/jumps resolve in X and flush D (2-cycle penalty when taken).
//      Loads/stores hold X until dbus_ready, so a load result is forwarded
//      through the same X->D bypass (no load-use logic needed).
//
// FAULT_HALT (polled build): on illegal instruction, ECALL/EBREAK, CSR
// write/unknown CSR, misaligned jump target, misaligned load/store, or a bus
// error (fetch or data):
//   core_fault = 1, core_fault_cause held until reset, fetch stops,
//   the faulting instruction and everything after it do not retire.
//   The watchdog then recovers the chip. halt_req is still honoured.
//
// PMU handshake: halt_req -> stop fetch (ibus_req = 0), finish the X
// instruction and its bus access, hold D in the skid register, then
// cpu_quiesced = 1. When halt_req drops, execution resumes at the next PC.
//
// Fault cause codes: pgv_defines.vh  FAULT_ILLEGAL / FAULT_MIS_FETCH /
//                                    FAULT_MIS_LDST / FAULT_BUS_ERR
// =============================================================================
`include "pgv_defines.vh"
`include "rv32i_defs.vh"
module pgv_core #(
    parameter RF_RESET = 0                  // 1 = clear x1..x31 on reset (sim)
)(
    input  wire        clk,             // clk_cpu (gated)
    input  wire        rst_n,           // rst_sys_n

    // IBUS
    output wire        ibus_req,
    output wire [31:0] ibus_addr,
    input  wire [31:0] ibus_rdata,
    input  wire        ibus_rvalid,
    input  wire        ibus_err,

    // DBUS
    output wire        dbus_req,
    output wire        dbus_we,
    output wire [3:0]  dbus_be,
    output wire [31:0] dbus_addr,
    output wire [31:0] dbus_wdata,
    input  wire [31:0] dbus_rdata,
    input  wire        dbus_ready,
    input  wire        dbus_err,

    // PMU handshake (halt_req already synced to clk_main at top)
    input  wire        halt_req,
    output reg         cpu_quiesced,

    // Fault
    output reg         core_fault,
    output reg  [2:0]  core_fault_cause
);
    // =========================================================================
    // Pipeline registers
    // =========================================================================
    reg [31:0] pc_f;                 // next fetch address
    reg        d_valid;              // D holds a real instruction
    reg [31:0] d_pc;
    reg        skid_valid;
    reg [31:0] skid_inst;
    reg        skid_err;

    reg        x_valid;
    reg [31:0] x_pc;
    reg [31:0] x_op1, x_op2, x_imm;
    reg [4:0]  x_rd;
    reg [2:0]  x_funct3;
    reg [11:0] x_csr_addr;
    reg [3:0]  x_alu_op;
    reg        x_alu_src_a_pc, x_alu_src_b_imm, x_rf_we;
    reg        x_is_load, x_is_store, x_is_branch, x_is_jal, x_is_jalr;
    reg        x_is_csr, x_illegal, x_fetch_err;

    // =========================================================================
    // D stage: skid select, decode, register file, X->D bypass
    // =========================================================================
    wire [31:0] d_inst     = skid_valid ? skid_inst : ibus_rdata;
    wire        d_fetch_err = skid_valid ? skid_err  : ibus_err;

    wire [4:0]  d_rs1, d_rs2, d_rd;
    wire [2:0]  d_funct3;
    wire [11:0] d_csr_addr;
    wire [31:0] d_imm;
    wire [3:0]  d_alu_op;
    wire d_alu_src_a_pc, d_alu_src_b_imm, d_rf_we;
    wire d_is_load, d_is_store, d_is_branch, d_is_jal, d_is_jalr;
    wire d_is_ecall, d_is_ebreak, d_is_csr, d_illegal;

    rv32i_decoder u_decoder (
        .instr(d_inst), .rs1(d_rs1), .rs2(d_rs2), .rd(d_rd), .funct3(d_funct3),
        .csr_addr(d_csr_addr), .imm(d_imm), .alu_op(d_alu_op),
        .alu_src_a_pc(d_alu_src_a_pc), .alu_src_b_imm(d_alu_src_b_imm), .rf_we(d_rf_we),
        .is_load(d_is_load), .is_store(d_is_store), .is_branch(d_is_branch),
        .is_jal(d_is_jal), .is_jalr(d_is_jalr), .is_ecall(d_is_ecall),
        .is_ebreak(d_is_ebreak), .is_csr(d_is_csr), .illegal_instr(d_illegal));

    wire        x_wb_en;
    wire [31:0] x_wb_data;
    wire [31:0] rf_rs1_data, rf_rs2_data;

    rv32i_regfile #(.RF_RESET(RF_RESET)) u_regfile (
        .clk(clk), .rst_n(rst_n),
        .rs1_addr(d_rs1), .rs2_addr(d_rs2), .rs1_data(rf_rs1_data), .rs2_data(rf_rs2_data),
        .we(x_wb_en), .rd_addr(x_rd), .rd_data(x_wb_data));

    // 1-level bypass: the instruction retiring in X this cycle -> D operands
    wire fwd_rs1 = x_wb_en && (x_rd != 5'd0) && (x_rd == d_rs1);
    wire fwd_rs2 = x_wb_en && (x_rd != 5'd0) && (x_rd == d_rs2);
    wire [31:0] d_op1 = fwd_rs1 ? x_wb_data : rf_rs1_data;
    wire [31:0] d_op2 = fwd_rs2 ? x_wb_data : rf_rs2_data;

    // =========================================================================
    // X stage: ALU, branch, LSU, CSR, exceptions
    // =========================================================================
    wire [31:0] alu_in_a = x_alu_src_a_pc  ? x_pc  : x_op1;
    wire [31:0] alu_in_b = x_alu_src_b_imm ? x_imm : x_op2;
    wire [31:0] alu_result;
    wire        branch_taken;

    rv32i_alu u_alu (
        .enable(x_valid && !core_fault), .alu_op(x_alu_op),
        .alu_a(alu_in_a), .alu_b(alu_in_b),
        .cmp_rs1(x_op1), .cmp_rs2(x_op2), .branch_funct3(x_funct3),
        .alu_result(alu_result), .branch_taken(branch_taken));

    // Exceptions known before the bus (from decode / fetch)
    wire [31:0] csr_rdata;
    wire        csr_bad;
    wire exc_fetch   = x_valid && x_fetch_err;
    wire exc_illegal = x_valid && !x_fetch_err && (x_illegal || (x_is_csr && csr_bad));
    wire pre_exc     = exc_fetch || exc_illegal;          // ECALL/EBREAK are in x_illegal

    wire ctrl_xfer = x_valid && !core_fault && !pre_exc &&
                     ((x_is_branch && branch_taken) || x_is_jal || x_is_jalr);
    wire [31:0] ctrl_target = x_is_jalr ? {alu_result[31:1], 1'b0} : alu_result;
    wire exc_mis_fetch = ctrl_xfer && ctrl_target[1];

    // LSU
    wire lsu_req_valid = x_valid && (x_is_load || x_is_store) && !core_fault && !pre_exc;
    wire lsu_misaligned, lsu_stall, lsu_busy, lsu_done, lsu_bus_err;
    wire [31:0] load_rdata;

    rv32i_lsu u_lsu (
        .req_valid(lsu_req_valid), .is_store(x_is_store), .funct3(x_funct3),
        .eff_addr(alu_result), .store_data(x_op2),
        .misaligned(lsu_misaligned), .lsu_stall(lsu_stall), .lsu_busy(lsu_busy),
        .lsu_done(lsu_done), .lsu_bus_err(lsu_bus_err), .load_rdata(load_rdata),
        .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_addr(dbus_addr),
        .dbus_wdata(dbus_wdata), .dbus_rdata(dbus_rdata), .dbus_ready(dbus_ready),
        .dbus_err(dbus_err));

    wire x_exc_any = !core_fault &&
                     (pre_exc || exc_mis_fetch || lsu_misaligned || lsu_bus_err);

    reg [2:0] fault_code;
    always @(*) begin
        if      (exc_fetch)      fault_code = `FAULT_BUS_ERR;     // ibus_err
        else if (exc_illegal)    fault_code = `FAULT_ILLEGAL;     // + ECALL/EBREAK/CSR
        else if (exc_mis_fetch)  fault_code = `FAULT_MIS_FETCH;
        else if (lsu_misaligned) fault_code = `FAULT_MIS_LDST;
        else if (lsu_bus_err)    fault_code = `FAULT_BUS_ERR;
        else                     fault_code = `FAULT_NONE;
    end

    // Writeback
    wire x_stall     = lsu_stall;
    wire x_retire_ok = x_valid && !core_fault && !x_stall && !x_exc_any;
    assign x_wb_en   = x_retire_ok && x_rf_we;
    assign x_wb_data = x_is_load               ? load_rdata :
                       (x_is_jal || x_is_jalr) ? (x_pc + 32'd4) :
                       x_is_csr                ? csr_rdata :
                                                 alu_result;

    rv32i_csr u_csr (
        .clk(clk), .rst_n(rst_n),
        .retire(x_retire_ok), .fault_set(x_exc_any), .fault_cause(fault_code),
        .fault_pc(x_pc), .csr_addr(x_csr_addr),
        .csr_rdata(csr_rdata), .csr_illegal(csr_bad));

    // =========================================================================
    // Redirect, fetch control, fault latch, quiesce
    // =========================================================================
    wire enter_fault = x_exc_any;
    wire redirect    = ctrl_xfer && !exc_mis_fetch;
    wire d_hold      = x_stall || halt_req || core_fault || enter_fault;

    assign ibus_req  = !d_hold && !redirect;
    assign ibus_addr = {pc_f[31:2], 2'b00};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            core_fault       <= 1'b0;
            core_fault_cause <= `FAULT_NONE;
        end else if (enter_fault) begin
            core_fault       <= 1'b1;
            core_fault_cause <= fault_code;
        end
    end

    // Quiesced: no instruction left in X (or faulted) and no bus access open.
    // D may still hold an instruction (kept in the skid register).
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) cpu_quiesced <= 1'b0;
        else        cpu_quiesced <= halt_req && (!x_valid || core_fault) && !lsu_busy;
    end

    // =========================================================================
    // Control registers (with reset)
    // =========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_f       <= `PGV_RESET_VECTOR;
            d_valid    <= 1'b0;
            d_pc       <= 32'd0;
            skid_valid <= 1'b0;
            skid_inst  <= 32'd0;
            skid_err   <= 1'b0;
            x_valid    <= 1'b0;
        end else begin
            // ---- F / D ----
            if (enter_fault || core_fault) begin
                d_valid    <= 1'b0;
                skid_valid <= 1'b0;
            end else if (redirect) begin
                pc_f       <= {ctrl_target[31:2], 2'b00};
                d_valid    <= 1'b0;
                skid_valid <= 1'b0;
            end else if (d_hold) begin
                if (d_valid && !skid_valid) begin       // save D before memory output changes
                    skid_valid <= 1'b1;
                    skid_inst  <= ibus_rdata;
                    skid_err   <= ibus_err;
                end
            end else begin
                d_valid    <= 1'b1;
                d_pc       <= pc_f;
                pc_f       <= pc_f + 32'd4;
                skid_valid <= 1'b0;
            end
            // ---- X valid ----
            if (enter_fault || core_fault || redirect) x_valid <= 1'b0;
            else if (!x_stall)                         x_valid <= d_valid && !halt_req;
        end
    end

    // =========================================================================
    // D -> X datapath registers (no reset: they only matter when x_valid = 1)
    // =========================================================================
    wire d_to_x = !x_stall && !halt_req && !redirect && !core_fault && !enter_fault && d_valid;
    always @(posedge clk) begin
        if (d_to_x) begin
            x_pc            <= d_pc;
            x_op1           <= d_op1;
            x_op2           <= d_op2;
            x_imm           <= d_imm;
            x_rd            <= d_rd;
            x_funct3        <= d_funct3;
            x_csr_addr      <= d_csr_addr;
            x_alu_op        <= d_alu_op;
            x_alu_src_a_pc  <= d_alu_src_a_pc;
            x_alu_src_b_imm <= d_alu_src_b_imm;
            x_rf_we         <= d_rf_we;
            x_is_load       <= d_is_load;
            x_is_store      <= d_is_store;
            x_is_branch     <= d_is_branch;
            x_is_jal        <= d_is_jal;
            x_is_jalr       <= d_is_jalr;
            x_is_csr        <= d_is_csr;
            x_illegal       <= d_illegal || d_is_ecall || d_is_ebreak;
            x_fetch_err     <= d_fetch_err;
        end
    end

    // IBUS has fixed latency 1, so ibus_rvalid is implied by d_valid.
    wire unused_ok = &{1'b0, ibus_rvalid, lsu_done, ctrl_target[0]};
endmodule
