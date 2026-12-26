// PMU plus its registers. power_top adds the reset and clock controllers.
`default_nettype none

module pmu_top #(
    parameter int unsigned TW = 12,
    parameter int unsigned FW = 4,
    parameter int unsigned T_WAKE_MIN = 2
) (
    input  wire logic          clk_aon,
    input  wire logic          rst_aon_n,

    input  wire logic          psel,
    input  wire logic          penable,
    input  wire logic          pwrite,
    input  wire logic [7:0]    paddr,
    input  wire logic [31:0]   pwdata,
    output wire logic [31:0]   prdata,
    output wire logic          pready,
    output wire logic          pslverr,
    input  wire logic          cfg_lock,

    input  wire logic          cpu_quiesced,
    input  wire logic          uart_idle,
    input  wire logic          ext_wake,
    input  wire logic          wake_evt,
    input  wire logic          warn_sync,
    input  wire logic          bod_ready,
    input  wire logic          sleep_ack,
    input  wire logic          wdt_wake_req,
    input  wire logic          res_ready,
    input  wire logic          sys_rst_active,
    input  wire logic [FW-1:0] fail_cnt,

    output wire logic          sleep_req,
    output wire logic [1:0]    sleep_class,
    output wire logic          wake_start,
    output wire logic          halt_req,
    output wire logic          clk_cpu_en,
    output wire logic          clk_mem_en,
    output wire logic          clk_per_en,
    output wire logic          pmu_rst_req,
    output wire logic          fail_inc,
    output wire logic          fail_clr,
    output wire logic          pmu_locked,
    output wire logic [1:0]    pmu_state
);
    wire logic [TW-1:0] cfg_t_enter, cfg_t_wake, cfg_t_gap;
    wire logic [1:0]    cfg_attempts, sw_sleep_class;
    wire logic [FW-1:0] cfg_fail_limit;
    wire logic          sw_sleep_req, lowv;
    wire logic [2:0]    wake_pend_clr, wake_pend, wake_cause;
    wire logic          entry_abort_evt, wake_fail_evt, forced_stop_evt;

    pmu #(.TW(TW), .FW(FW), .T_WAKE_MIN(T_WAKE_MIN)) u_pmu (.*);

    // fail_clr pulses exactly when a wake succeeds, so it doubles as "woke".
    pmu_regs #(.TW(TW), .FW(FW)) u_regs (.woke_evt(fail_clr), .*);
endmodule

`default_nettype wire
