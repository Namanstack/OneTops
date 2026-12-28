`timescale 1ns/1ps
// =============================================================================
// pgv_pmu.v -- chip adapter for PMU v0.3 (needs team review)
//
// pmu/pmu.sv is the state machine, pmu/pmu_regs.sv the registers. This file
// keeps the pgv_top ports unchanged and translates state and class codes.
// Register offsets: PMU_REGISTER_MAP.md (v0.3). They differ from v1.2.2, so
// firmware must change with this file (see sw/app/sleep.S).
//
// Lockout belongs to SYS: the state machine is never allowed to lock itself.
// Not available in v0.3: wake-source enables, BOD_SLEEP_EN.
// cpu_idle is tied to 0 (the core has no such output): keep AUTO_IDLE_EN = 0.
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
    localparam SY = 1'b1;   // pgv_top already synchronises these inputs
    wire [23:0] cfg_t_enter, cfg_t_wake, cfg_t_wake_max, cfg_t_gap, cfg_idle_limit, learned;
    wire [1:0] cfg_attempts, sw_sleep_class, core_class, core_state;
    wire [3:0] cfg_fail_limit;
    wire ai, sw_sleep_req, creq, fail_clr, locked, lowv, hold, e1,e2,e3, qs,us,is, cc,cm,cp, frst, finc, hreq;
    wire [2:0] wake_pend_clr, wake_pend, wake_cause, full;
    reg [3:0] fail_cnt;
    always @(posedge clk_aon or negedge rst_aon_n)
        if (!rst_aon_n) fail_cnt <= 0;
        else if (fail_clr) fail_cnt <= 0;
        else if (finc && fail_cnt != 4'hF) fail_cnt <= fail_cnt + 1;
    // SYS owns lockout: never let the FSM lock by itself
    wire [3:0] lim1 = (cfg_fail_limit == 0) ? 4'd0 : (&cfg_fail_limit) ? 4'd13 : cfg_fail_limit - 4'd1;
    wire [3:0] fc = (fail_cnt > lim1) ? lim1 : fail_cnt;
    wire rr = res_ready & ~sys_rst_active;
    pmu #(.T_WAKE_MIN(T_WAKE_MIN), .INPUTS_SYNCED(SY)) u_fsm (.clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
      .cfg_t_enter(cfg_t_enter), .cfg_t_wake(cfg_t_wake), .cfg_t_wake_max(cfg_t_wake_max), .cfg_auto_idle_en(ai),
      .cfg_idle_limit(cfg_idle_limit), .cfg_t_gap(cfg_t_gap), .cfg_attempts(cfg_attempts), .cfg_fail_limit(cfg_fail_limit),
      .sw_sleep_req(sw_sleep_req), .sw_sleep_class(sw_sleep_class), .wake_pend_clr(wake_pend_clr),
      .cpu_quiesced(cpu_quiesced), .cpu_idle(1'b0), .uart_idle(~uart_busy), .ext_wake(ext_wake), .wake_evt(wake_evt),
      .warn_sync(warn_sync), .bod_ready(bod_ready), .sleep_ack(sleep_ack), .wdt_wake_req(wdt_wake_req), .res_ready(rr),
      .sys_rst_active(sys_rst_active), .fail_cnt(fc), .sleep_req(creq), .sleep_class(core_class), .wake_start(wake_start),
      .halt_req(hreq), .clk_cpu_en(cc), .clk_mem_en(cm), .clk_per_en(cp), .pmu_rst_req(frst), .fail_inc(finc),
      .fail_clr(fail_clr), .pmu_locked(locked), .pmu_state(core_state), .wake_pend(wake_pend), .wake_cause(wake_cause),
      .lowv(lowv), .entry_abort_evt(e1), .wake_fail_evt(e2), .forced_stop_evt(e3), .pmu_state_full(full),
      .learned_wake_lat(learned), .sleep_hold(hold), .quiet_status(qs), .uart_idle_status(us), .cpu_idle_status(is));
    pmu_regs u_regs (.clk_aon(clk_aon), .rst_aon_n(rst_aon_n), .psel(psel), .penable(penable), .pwrite(pwrite),
      .paddr(paddr), .pwdata(pwdata), .prdata(prdata), .pready(pready), .pslverr(pslverr), .cfg_lock(aon_lock),
      .cfg_t_enter(cfg_t_enter), .cfg_t_wake(cfg_t_wake), .cfg_t_wake_max(cfg_t_wake_max), .cfg_t_gap(cfg_t_gap),
      .cfg_idle_limit(cfg_idle_limit), .cfg_auto_idle_en(ai), .cfg_attempts(cfg_attempts), .cfg_fail_limit(cfg_fail_limit),
      .sw_sleep_req(sw_sleep_req), .sw_sleep_class(sw_sleep_class), .wake_pend_clr(wake_pend_clr), .pmu_state(core_state),
      .pmu_state_full(full), .pmu_locked(locked|lockout), .lowv(lowv), .wake_pend(wake_pend), .wake_cause(wake_cause),
      .fail_cnt(fail_cnt), .entry_abort_evt(e1), .wake_fail_evt(e2), .forced_stop_evt(e3), .woke_evt(fail_clr),
      .learned_wake_lat(learned), .sleep_class(core_class), .sleep_hold(hold), .sleep_req(creq), .halt_req(hreq),
      .clk_cpu_en(cc), .clk_mem_en(cm), .clk_per_en(cp), .quiet_status(qs), .uart_idle_status(us), .cpu_idle_status(is),
      .sleep_ack(sleep_ack), .res_ready(res_ready), .sys_rst_active(sys_rst_active), .warn_sync(warn_sync), .bod_ready(bod_ready));
    reg creq_q, asleep_q;
    wire asleep = full == 3'd1 | full == 3'd2;
    always @(posedge clk_aon or negedge rst_aon_n)
        if (!rst_aon_n) begin creq_q <= 0; asleep_q <= 0; end
        else begin creq_q <= creq | lockout; asleep_q <= asleep; end
    assign sleep_req = (creq | lockout) & creq_q;   // one cycle late: sleep_class is stable first
    assign wt_restart = asleep & ~asleep_q;
    assign cpu_en = cc & ~lockout, mem_en = cm & ~lockout, per_en = cp & ~lockout;
    assign halt_req = hreq | lockout, pmu_rst_req = frst & ~lockout, fail_pulse = finc & ~lockout;
    assign sleep_class = (lockout | core_class == 2'b11) ? `SLP_DEEP : core_class == 2'b10 ? `SLP_SLEEP : `SLP_IDLE;
    assign pmu_state = lockout ? `PMU_SLEEP : full==0 ? `PMU_ACTIVE : full==1 ? `PMU_IDLE : (full==2|full==7) ? `PMU_SLEEP :
                       full==4 ? `PMU_ENTERING : full==6 ? `PMU_WAKE_FAIL : `PMU_WAKE;
endmodule
