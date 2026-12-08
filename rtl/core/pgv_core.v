`timescale 1ns/1ps
// =============================================================================
// pgv_core.v -- RV32I 3-stage core WRAPPER (v1.2 section 5)
// Owner: Naman, Krish.   Status: STUB (ports frozen)
//
// Your existing pipeline goes INSIDE this module. Connect its instruction
// and data memory ports to IBUS / DBUS (protocol: see pgv_bus.v header)
// instead of private memories.
//
// The stub fetches nothing and reports quiesced whenever halted.
//
// TODO(owner), in this order:
//   [ ] Plug in existing pipeline; reset PC = PGV_RESET_VECTOR (0x0000_0000)
//   [ ] JAL, JALR, LUI, AUIPC   (Boot ROM needs them)
//   [ ] BLT, BGE, BLTU, BGEU
//   [ ] LB, LH, LBU, LHU, SB, SH (dbus_be from funct3 + addr[1:0])
//   [ ] CSR read: mcycle, minstret, ID CSRs, mfaultcause (0x7C0), mfaultpc (0x7C1)
//   [ ] FENCE = NOP. ECALL/EBREAK/unknown -> FAULT_HALT
//   [ ] FAULT_HALT: stop fetch, core_fault=1, hold core_fault_cause until reset
//   [ ] halt_req: stop fetch, drain ID/EX + bus, then cpu_quiesced=1;
//       resume from next PC when halt_req drops
//   [ ] tb/tb_core.v running programs built with the GNU toolchain
// =============================================================================
`include "pgv_defines.vh"
module pgv_core (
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
    output wire        cpu_quiesced,

    // Fault
    output wire        core_fault,
    output wire [2:0]  core_fault_cause
);
    // ----------------------- STUB BODY -----------------------
    assign ibus_req         = 1'b0;
    assign ibus_addr        = `PGV_RESET_VECTOR;
    assign dbus_req         = 1'b0;
    assign dbus_we          = 1'b0;
    assign dbus_be          = 4'h0;
    assign dbus_addr        = 32'h0;
    assign dbus_wdata       = 32'h0;
    assign cpu_quiesced     = halt_req;
    assign core_fault       = 1'b0;
    assign core_fault_cause = `FAULT_NONE;
endmodule
