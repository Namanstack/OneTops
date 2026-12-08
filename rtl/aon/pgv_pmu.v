`timescale 1ns/1ps
// =============================================================================
// pgv_pmu.v -- Power Management Unit (v1.2 sections 1 and 7)
// Owner: Siddhi.   Status: STUB (ports frozen, body to be written)
//
// The stub keeps the chip ACTIVE forever: all clocks on, no sleep.
//
// TODO(owner): replace the body. Do NOT change the port list without a
// team review. Must implement:
//   [ ] 6 states: ACTIVE IDLE ENTERING SLEEP WAKE WAKE_FAIL (pgv_defines.vh)
//   [ ] Sleep entry: halt_req + sleep_req; gate clocks only when
//       cpu_quiesced & sleep_ack & (uart idle unless class IDLE)
//   [ ] enter_cnt == T_ENTER_MAX or wake event -> abort to ACTIVE, ENTER_ABORT
//   [ ] Wake gate: enabled source AND bod_ready AND !warn_sync
//   [ ] Learned wake timeout, doubling per retry, saturated MIN/MAX
//   [ ] WAKE_FAIL -> SLEEP, fail_pulse
//   [ ] BOD_SLEEP_EN: warn_sync in ACTIVE -> entry with class DEEP
//   [ ] lockout: stay with all clocks off
//   [ ] Registers: PMU_CTRL, PMU_SLEEP_REQ (never locked), PMU_STATUS,
//       PMU_WAKE_CTRL, PMU_WAKE_CAUSE, PMU_WAKE_MIN/MAX, T_ENTER_MAX
//   [ ] Self-checking testbench tb/tb_pmu.v + formal (WAKE exits within W_max)
// =============================================================================
`include "pgv_defines.vh"
module pgv_pmu (
    input  wire        clk_aon,
    input  wire        rst_aon_n,

    // APB slave (PADDR[7:0] inside the PMU window)
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // Core handshake (already synced into clk_aon at top level)
    output wire        halt_req,       // -> core (top syncs to clk_main)
    input  wire        cpu_quiesced,   // synced
    input  wire        uart_busy,      // synced

    // WDT handshake
    output wire        sleep_req,
    output wire [1:0]  sleep_class,    // stable before sleep_req rises
    input  wire        sleep_ack,
    output wire        wake_start,     // 1-cycle pulse at WAKE entry
    input  wire        wdt_wake_req,

    // Wake sources and supply
    input  wire        wake_evt,       // wake timer, 1-cycle pulse
    input  wire        ext_wake,       // synced level; PMU does edge detect
    output wire        wt_restart,     // pulse: restart wake timer on sleep entry
    input  wire        warn_sync,      // from BOD
    input  wire        bod_ready,      // from BOD

    // Reset controller / SYS
    input  wire        res_ready,
    input  wire        lockout,
    output wire        pmu_rst_req,
    output wire        fail_pulse,     // 1-cycle pulse on WAKE_FAIL

    // Clock enables (clk_aon domain; clk_ctrl syncs them)
    output wire        cpu_en,
    output wire        mem_en,
    output wire        per_en,

    // Status / debug
    output wire [2:0]  pmu_state
);
    // ----------------------- STUB BODY -----------------------
    assign prdata      = 32'h0;
    assign pready      = 1'b1;
    assign pslverr     = 1'b0;
    assign halt_req    = 1'b0;
    assign sleep_req   = 1'b0;
    assign sleep_class = `SLP_IDLE;
    assign wake_start  = 1'b0;
    assign wt_restart  = 1'b0;
    assign pmu_rst_req = 1'b0;
    assign fail_pulse  = 1'b0;
    assign cpu_en      = 1'b1;
    assign mem_en      = 1'b1;
    assign per_en      = 1'b1;
    assign pmu_state   = `PMU_ACTIVE;
endmodule
