`timescale 1ns/1ps
// =============================================================================
// pgv_pmu.v -- Power Management Unit (v1.2 sections 1 and 7)
// Status: COMPLETE v1 (tb/tb_pmu.v, tb/tb_top_sleep.v and formal/pmu.sby pass),
//         except the learned wake timeout: T_WAKE is a register and doubles on
//         each retry.
//
// Chip wrapper: pmu/pmu.sv is the state machine, pmu/pmu_regs.sv the registers.
// This file translates between them and the chip's encodings.
//
// PORT CHANGE (v1.2.2, needs team review): inputs sys_rst_active and aon_lock.
//   Without sys_rst_active a WDT or software reset during sleep leaves the
//   clocks off, and a forced stop cannot tell when its reset has happened.
//
// Registers (PADDR[7:0]). Offsets are proposals, confirm against the Sheet.
//  0x00 PMU_CTRL       [0] sleep request (W)  [2:1] class: 01 IDLE, 10 SLEEP
//                      never locked
//  0x04 PMU_STATUS     [1:0] state  [3] locked  [6:4] wake cause {wdt,ext,timer}
//                      W1C: [8] ENTRY_ABORT [9] WAKE_FAIL [10] FORCED_STOP
//                      [11] WOKE [12] LOW_VOLT    [19:16] failed wakes in a row
//  0x08 PMU_WAKE_PEND  [2:0] {wdt,ext,timer} (W1C)
//  0x0C PMU_ENTER_TMO  [11:0] T_ENTER_MAX (reset 64)               locked
//  0x10 PMU_WAKE_TMO   [11:0] T_WAKE (150)  [27:16] T_GAP (4)      locked
//  0x14 PMU_RETRY      [1:0] attempts (3)  [11:8] fail limit (3)   locked
//  0x18 PMU_WAKE_CTRL  [0] timer wake EN  [1] ext wake EN
//                      [8] BOD_SLEEP_EN  (all reset to 1)          locked
//  All times are clk_aon cycles. Bad offset, bad class or locked -> PSLVERR.
//
// Failed wakes: every failure pulses fail_pulse (SYS counts it). From the
// PMU_RETRY limit onwards a system reset is requested as well. SYS decides the
// lockout; the PMU then stops all clocks until rst_aon_n.
// =============================================================================
`include "pgv_defines.vh"
module pgv_pmu #(
    parameter T_WAKE_MIN = 24           // must exceed the reset stretch + res_ready delay
)(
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
    input  wire        sys_rst_active, // v1.2.2: 1 while rst_sys_n is asserted
    input  wire        aon_lock,       // v1.2.2: AON_WR_LOCK, locks the settings
    output wire        pmu_rst_req,
    output wire        fail_pulse,     // 1-cycle pulse on WAKE_FAIL

    // Clock enables (clk_aon domain; clk_ctrl syncs them)
    output wire        cpu_en,
    output wire        mem_en,
    output wire        per_en,

    // Status / debug
    output wire [2:0]  pmu_state
);
    wire [11:0] cfg_t_enter, cfg_t_wake, cfg_t_gap;
    wire [1:0]  cfg_attempts, cfg_wake_en, sw_sleep_class;
    wire [3:0]  cfg_fail_limit;
    wire        cfg_bod_sleep, sw_sleep_req;
    wire [2:0]  wake_pend_clr, wake_pend, wake_cause;
    wire        core_sleep_req, fail_clr, pmu_locked, lowv;
    wire [1:0]  core_class, core_state;
    wire        entry_abort_evt, wake_fail_evt, forced_stop_evt;

    // Failed wakes in a row. SYS keeps the total that decides the lockout.
    reg [3:0] fail_cnt;
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n)                          fail_cnt <= 4'd0;
        else if (fail_clr)                       fail_cnt <= 4'd0;
        else if (fail_pulse && fail_cnt != 4'hF) fail_cnt <= fail_cnt + 4'd1;
    end

    pmu #(.T_WAKE_MIN(T_WAKE_MIN)) u_fsm (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .cfg_t_enter(cfg_t_enter), .cfg_t_wake(cfg_t_wake), .cfg_t_gap(cfg_t_gap),
        .cfg_attempts(cfg_attempts), .cfg_fail_limit(cfg_fail_limit),
        .cfg_wake_en(cfg_wake_en), .cfg_bod_sleep(cfg_bod_sleep),
        .sw_sleep_req(sw_sleep_req), .sw_sleep_class(sw_sleep_class), .wake_pend_clr(wake_pend_clr),
        .cpu_quiesced(cpu_quiesced), .uart_idle(~uart_busy), .ext_wake(ext_wake),
        .wake_evt(wake_evt), .warn_sync(warn_sync), .bod_ready(bod_ready),
        .sleep_ack(sleep_ack), .wdt_wake_req(wdt_wake_req),
        // res_ready falls 2 cycles after the reset starts: mask the old value
        .res_ready(res_ready & ~sys_rst_active), .sys_rst_active(sys_rst_active),
        .fail_cnt(fail_cnt), .lockout(lockout),
        .sleep_req(core_sleep_req), .sleep_class(core_class), .wake_start(wake_start),
        .halt_req(halt_req), .clk_cpu_en(cpu_en), .clk_mem_en(mem_en), .clk_per_en(per_en),
        .pmu_rst_req(pmu_rst_req), .fail_inc(fail_pulse), .fail_clr(fail_clr),
        .pmu_locked(pmu_locked), .pmu_state(core_state), .wake_pend(wake_pend),
        .wake_cause(wake_cause), .lowv(lowv), .entry_abort_evt(entry_abort_evt),
        .wake_fail_evt(wake_fail_evt), .forced_stop_evt(forced_stop_evt));

    pmu_regs u_regs (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr), .cfg_lock(aon_lock),
        .cfg_t_enter(cfg_t_enter), .cfg_t_wake(cfg_t_wake), .cfg_t_gap(cfg_t_gap),
        .cfg_attempts(cfg_attempts), .cfg_fail_limit(cfg_fail_limit),
        .cfg_wake_en(cfg_wake_en), .cfg_bod_sleep(cfg_bod_sleep),
        .sw_sleep_req(sw_sleep_req), .sw_sleep_class(sw_sleep_class), .wake_pend_clr(wake_pend_clr),
        .pmu_state(core_state), .pmu_locked(pmu_locked), .lowv(lowv), .wake_pend(wake_pend),
        .wake_cause(wake_cause), .fail_cnt(fail_cnt), .entry_abort_evt(entry_abort_evt),
        .wake_fail_evt(wake_fail_evt), .forced_stop_evt(forced_stop_evt), .woke_evt(fail_clr));

    // sleep_req rises one cycle late so that sleep_class is stable first.
    // wt_restart: clocks have just stopped (IDLE or SLEEP), also after a failed wake.
    wire asleep = (core_state == 2'b01) | (core_state == 2'b10 & ~mem_en);
    reg  sleep_req_q, asleep_q;
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            sleep_req_q <= 1'b0; asleep_q <= 1'b0;
        end else begin
            sleep_req_q <= core_sleep_req; asleep_q <= asleep;
        end
    end
    assign sleep_req  = core_sleep_req & sleep_req_q;
    assign wt_restart = asleep & ~asleep_q;

    // Core: 01 IDLE, 10 SLEEP, 11 HOLD (low voltage or locked). Chip: DEEP = HOLD.
    assign sleep_class = (core_class == 2'b11) ? `SLP_DEEP  :
                         (core_class == 2'b10) ? `SLP_SLEEP : `SLP_IDLE;

    assign pmu_state = (core_state == 2'b00) ? `PMU_ACTIVE :
                       (core_state == 2'b01) ? `PMU_IDLE :
                       (core_state == 2'b10) ? (mem_en ? `PMU_ENTERING : `PMU_SLEEP) :
                       pmu_rst_req           ? `PMU_WAKE_FAIL : `PMU_WAKE;
endmodule
