// APB3 register bank. Register offsets and bit fields: PMU_REGISTER_MAP.md.
// Configuration writes are shadowed while the PMU is not ACTIVE.
`default_nettype none
module pmu_regs #(
    parameter integer TW = 24,
    parameter integer FW = 4,
    parameter logic [TW-1:0] RST_T_ENTER = TW'(64),
    parameter logic [TW-1:0] RST_T_WAKE = TW'(150),
    parameter logic [TW-1:0] RST_T_WAKE_MAX = TW'(600),
    parameter logic [TW-1:0] RST_T_GAP = TW'(4),
    parameter logic [TW-1:0] RST_IDLE_LIMIT = TW'(256),
    parameter logic [1:0] RST_ATTEMPTS = 3,
    parameter logic [FW-1:0] RST_FAIL_LIMIT = FW'(3)
) (
    input wire logic clk_aon, rst_aon_n,
    input wire logic psel, penable, pwrite,
    input wire logic [7:0] paddr,
    input wire logic [31:0] pwdata,
    output logic [31:0] prdata,
    output wire logic pready, pslverr,
    input wire logic cfg_lock,
    output logic [TW-1:0] cfg_t_enter, cfg_t_wake, cfg_t_wake_max, cfg_t_gap, cfg_idle_limit,
    output logic cfg_auto_idle_en,
    output logic [1:0] cfg_attempts,
    output logic [FW-1:0] cfg_fail_limit,
    output wire logic sw_sleep_req,
    output wire logic [1:0] sw_sleep_class,
    output wire logic [2:0] wake_pend_clr,
    input wire logic [1:0] pmu_state,
    input wire logic [2:0] pmu_state_full,
    input wire logic pmu_locked, lowv,
    input wire logic [2:0] wake_pend, wake_cause,
    input wire logic [FW-1:0] fail_cnt,
    input wire logic entry_abort_evt, wake_fail_evt, forced_stop_evt, woke_evt,
    input wire logic [TW-1:0] learned_wake_lat,
    input wire logic [1:0] sleep_class,
    input wire logic sleep_hold, sleep_req, halt_req, clk_cpu_en, clk_mem_en, clk_per_en,
    input wire logic quiet_status, uart_idle_status, cpu_idle_status,
    input wire logic sleep_ack, res_ready, sys_rst_active, warn_sync, bod_ready
);
    localparam logic [7:0] A_CTRL = 8'h00, A_REQ = 8'h04, A_STATUS = 8'h08,
        A_IDLE = 8'h0C, A_WAKE_MIN = 8'h10, A_WAKE_MAX = 8'h14, A_LAT = 8'h18,
        A_RETRY = 8'h1C, A_ENTER = 8'h20, A_MODE = 8'h24, A_CAUSE = 8'h28,
        A_GAP = 8'h2C, A_PEND = 8'h30;

    logic [TW-1:0] r_enter, r_wake, r_max, r_gap, r_idle;
    logic auto_idle_en;
    logic [1:0] r_attempts;
    logic [FW-1:0] r_limit;
    logic [3:0] sticky;
    wire logic access = psel & penable;
    wire logic is_cfg = paddr == A_CTRL || paddr == A_IDLE || paddr == A_WAKE_MIN ||
                        paddr == A_WAKE_MAX || paddr == A_RETRY || paddr == A_ENTER || paddr == A_GAP;
    wire logic is_ro = paddr == A_LAT || paddr == A_MODE || paddr == A_CAUSE;
    wire logic mapped = is_cfg || is_ro || paddr == A_REQ || paddr == A_STATUS || paddr == A_PEND;
    wire logic bad_cls = (paddr == A_REQ) && pwdata[0] && (pwdata[2:1] == 2'b00);
    wire logic err = !mapped || (pwrite && ((is_cfg && cfg_lock) || is_ro || bad_cls));
    wire logic wr = access && pwrite && !err;
    assign pready = 1'b1;
    assign pslverr = access && err;
    assign sw_sleep_req = wr && (paddr == A_REQ) && pwdata[0];
    assign sw_sleep_class = pwdata[2:1];
    assign wake_pend_clr = (wr && paddr == A_PEND) ? pwdata[2:0] : '0;
    wire logic [3:0] sticky_clr = (wr && paddr == A_STATUS) ? pwdata[11:8] : '0;
    wire logic [3:0] sticky_set = {woke_evt, forced_stop_evt, wake_fail_evt, entry_abort_evt};

    always_ff @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            auto_idle_en <= 0;
            r_idle <= RST_IDLE_LIMIT; r_enter <= RST_T_ENTER;
            r_wake <= RST_T_WAKE; r_max <= RST_T_WAKE_MAX; r_gap <= RST_T_GAP;
            r_attempts <= RST_ATTEMPTS; r_limit <= RST_FAIL_LIMIT;
            cfg_auto_idle_en <= 0; cfg_idle_limit <= RST_IDLE_LIMIT; cfg_t_enter <= RST_T_ENTER;
            cfg_t_wake <= RST_T_WAKE; cfg_t_wake_max <= RST_T_WAKE_MAX; cfg_t_gap <= RST_T_GAP;
            cfg_attempts <= RST_ATTEMPTS; cfg_fail_limit <= RST_FAIL_LIMIT;
            sticky <= '0;
        end else begin
            if (wr) case (paddr)
                A_CTRL: auto_idle_en <= pwdata[0];
                A_IDLE: r_idle <= pwdata[TW-1:0];
                A_ENTER: r_enter <= pwdata[TW-1:0];
                A_WAKE_MIN: r_wake <= pwdata[TW-1:0];
                A_WAKE_MAX: r_max <= pwdata[TW-1:0];
                A_GAP: r_gap <= pwdata[TW-1:0];
                A_RETRY: begin r_attempts <= pwdata[1:0]; r_limit <= pwdata[8 +: FW]; end
                default: ;
            endcase
            if (pmu_state == 2'b00) begin
                cfg_auto_idle_en <= auto_idle_en; cfg_idle_limit <= r_idle;
                cfg_t_enter <= r_enter; cfg_t_wake <= r_wake;
                cfg_t_wake_max <= r_max; cfg_t_gap <= r_gap;
                cfg_attempts <= r_attempts; cfg_fail_limit <= r_limit;
            end
            sticky <= (sticky & ~sticky_clr) | sticky_set;
        end
    end

    always_comb begin
        prdata = '0;
        if (psel && !pwrite) case (paddr)
            A_CTRL: prdata[0] = auto_idle_en;
            A_STATUS: begin
                prdata[2:0] = pmu_state_full;
                prdata[3] = lowv;
                prdata[4] = pmu_locked;
                prdata[5] = quiet_status;
                prdata[6] = uart_idle_status;
                prdata[7] = sleep_ack;
                prdata[11:8] = sticky;
                prdata[12] = res_ready;
                prdata[13] = sys_rst_active;
                prdata[14] = warn_sync && bod_ready;
                prdata[15] = cpu_idle_status;
                prdata[16 +: FW] = fail_cnt;
            end
            A_IDLE: prdata[TW-1:0] = r_idle;
            A_WAKE_MIN: prdata[TW-1:0] = r_wake;
            A_WAKE_MAX: prdata[TW-1:0] = r_max;
            A_LAT: prdata[TW-1:0] = learned_wake_lat;
            A_RETRY: begin prdata[1:0] = r_attempts; prdata[8 +: FW] = r_limit; end
            A_ENTER: prdata[TW-1:0] = r_enter;
            A_MODE: prdata[7:0] = {clk_per_en, clk_mem_en, clk_cpu_en, halt_req, sleep_req, sleep_hold, sleep_class};
            A_CAUSE: prdata[2:0] = wake_cause;
            A_GAP: prdata[TW-1:0] = r_gap;
            A_PEND: prdata[2:0] = wake_pend;
            default: ;
        endcase
    end
    wire logic unused_ok = &{1'b0, pwdata};
`ifdef FORMAL
    `include "pmu_regs_props.svh"
`endif
endmodule
`default_nettype wire
