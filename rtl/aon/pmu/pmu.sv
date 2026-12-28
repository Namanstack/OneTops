// PowerGuard-V Power Management Unit.
// Implements PMU_SPEC.md v0.3. Rule numbers (R0-R21) refer to section 5.
// Register access is outside this module: cfg_* inputs come from the AON
// registers, already in the clk_aon domain.
`default_nettype none

module pmu #(
    parameter integer TW = 24,  // width of the timeout settings
    parameter integer FW = 4,   // width of the failed-wake counter
    // Smallest T_WAKE. The chip sets it above the reset stretch, otherwise a
    // short setting would make every restart time out and end in LOCKED.
    parameter integer T_WAKE_MIN = 2,
    parameter bit ADAPTIVE_WAKE = 1,
    // FIX 1: cycles to wait in ACTIVE before a new entry. Longest halt_req ->
    // core -> cpu_quiesced round trip in clk_aon cycles (0 to 31).
    parameter integer T_SETTLE = 12,
    parameter bit INPUTS_SYNCED = 0,
    parameter bit QUIET_SYNCED = INPUTS_SYNCED,
    parameter bit UART_SYNCED = INPUTS_SYNCED,
    parameter bit IDLE_SYNCED = INPUTS_SYNCED,
    parameter bit EXT_WAKE_SYNCED = INPUTS_SYNCED
) (
    input  wire logic          clk_aon,
    input  wire logic          rst_aon_n,

    // Settings. Out-of-range values are clamped here.
    input  wire logic [TW-1:0] cfg_t_enter,     // T_ENTER_MAX, min 1
    input  wire logic [TW-1:0] cfg_t_wake,      // T_WAKE, min T_WAKE_MIN
    input  wire logic [TW-1:0] cfg_t_wake_max,  // maximum for each attempt
    input  wire logic          cfg_auto_idle_en,
    input  wire logic [TW-1:0] cfg_idle_limit,
    input  wire logic [TW-1:0] cfg_t_gap,       // T_GAP, min 1
    input  wire logic [1:0]    cfg_attempts,    // wake attempts, 1 to 3
    input  wire logic [FW-1:0] cfg_fail_limit,  // 1 to 2^FW-2

    // Firmware
    input  wire logic          sw_sleep_req,
    input  wire logic [1:0]    sw_sleep_class,
    input  wire logic [2:0]    wake_pend_clr,   // write 1 to clear

    // Asynchronous inputs, synchronised here
    input  wire logic          cpu_quiesced,
    input  wire logic          cpu_idle,        // independent idle/activity indication
    input  wire logic          uart_idle,
    input  wire logic          ext_wake,

    // clk_aon inputs
    input  wire logic          wake_evt,
    input  wire logic          warn_sync,
    input  wire logic          bod_ready,
    input  wire logic          sleep_ack,
    input  wire logic          wdt_wake_req,
    input  wire logic          res_ready,
    input  wire logic          sys_rst_active,
    input  wire logic [FW-1:0] fail_cnt,        // held in the POR-only domain

    // Watchdog
    output logic               sleep_req,
    output logic [1:0]         sleep_class,
    output logic               wake_start,

    // Core, clocks, reset
    output logic               halt_req,
    output logic               clk_cpu_en,
    output logic               clk_mem_en,
    output logic               clk_per_en,
    output logic               pmu_rst_req,
    output logic               fail_inc,        // counter owner adds 1
    output logic               fail_clr,
    output logic               pmu_locked,

    // Status
    output logic [1:0]         pmu_state,
    output logic [2:0]         wake_pend,       // {wdt, ext, timer}
    output logic [2:0]         wake_cause,
    output logic               lowv,
    output logic               entry_abort_evt, // one-cycle pulses for the
    output logic               wake_fail_evt,   // sticky status flags
    output logic               forced_stop_evt,
    output logic [2:0]         pmu_state_full,
    output logic [TW-1:0]      learned_wake_lat,
    output wire logic          sleep_hold,     // disambiguates low-voltage HOLD from DEEP
    output wire logic          quiet_status,
    output wire logic          uart_idle_status,
    output wire logic          cpu_idle_status
);

    localparam logic [1:0] CLS_NONE  = 2'b00;
    localparam logic [1:0] CLS_IDLE  = 2'b01;
    localparam logic [1:0] CLS_SLEEP = 2'b10;
    localparam logic [1:0] CLS_DEEP  = 2'b11;
    localparam logic [1:0] CLS_HOLD  = CLS_DEEP;  // distinguished by sleep_hold

    // One-hot. Plain constants, not an enum: a disturbed flop can hold any value.
    localparam logic [7:0] S_ACTIVE   = 8'b0000_0001;
    localparam logic [7:0] S_ENTERING = 8'b0000_0010;
    localparam logic [7:0] S_IDLE     = 8'b0000_0100;
    localparam logic [7:0] S_SLEEP    = 8'b0000_1000;
    localparam logic [7:0] S_WAKE     = 8'b0001_0000;
    localparam logic [7:0] S_GAP      = 8'b0010_0000;
    localparam logic [7:0] S_RST_REQ  = 8'b0100_0000;
    localparam logic [7:0] S_LOCKED   = 8'b1000_0000;

    // ------------------------------------------------------------------
    // Synchronisers. Reset values are the safe ones: not quiet, not idle.
    // ------------------------------------------------------------------
    (* async_reg = "true" *) logic [2:0] quiet_ff;
    (* async_reg = "true" *) logic [1:0] uart_ff, idle_ff;
    (* async_reg = "true" *) logic [2:0] ext_ff;
    logic       sys_rst_q;

    always_ff @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            quiet_ff  <= '0;
            uart_ff   <= '0;
            idle_ff   <= '0;
            ext_ff    <= '0;
            sys_rst_q <= 1'b1;
        end else begin
            quiet_ff  <= {quiet_ff[1:0], cpu_quiesced};
            uart_ff   <= {uart_ff[0], uart_idle};
            idle_ff   <= {idle_ff[0], cpu_idle};
            ext_ff    <= {ext_ff[1:0], ext_wake};
            sys_rst_q <= sys_rst_active;
        end
    end

    // Two samples in a row, so that if the two synchronisers settle one cycle
    // apart, a UART that has just become busy is still seen before "quiet".
    wire logic quiet     = QUIET_SYNCED ? (cpu_quiesced & quiet_ff[0]) : (quiet_ff[1] & quiet_ff[2]);
    wire logic uart_ok   = UART_SYNCED ? uart_idle : uart_ff[1];
    wire logic idle_ok   = IDLE_SYNCED ? cpu_idle : idle_ff[1];
    wire logic ext_pulse = EXT_WAKE_SYNCED ? (ext_wake & ~ext_ff[0]) : (ext_ff[1] & ~ext_ff[2]);
    assign quiet_status = quiet;
    assign uart_idle_status = uart_ok;
    assign cpu_idle_status = idle_ok;
    wire logic sys_rst   = sys_rst_active & ~sys_rst_q;
    wire logic warn      = warn_sync & bod_ready;

    // ------------------------------------------------------------------
    // Clamped settings
    // ------------------------------------------------------------------
    // Two extra bits hold the longest attempt, T_WAKE * 4.
    localparam integer CW = TW + 2;

    wire logic [CW-1:0] t_enter = (cfg_t_enter == '0) ? CW'(1) : CW'(cfg_t_enter);
    // Min dominates an inconsistent max; the integration floor dominates both.
    // Ceil(1.5 * learned) in extended width avoids overflow.
    localparam logic [TW-1:0] WAKE_FLOOR = (64'(T_WAKE_MIN) > ((64'd1 << TW)-1)) ? {TW{1'b1}} : TW'(T_WAKE_MIN);
    wire logic [CW-1:0] t_min = (cfg_t_wake < WAKE_FLOOR) ? CW'(WAKE_FLOOR) : CW'(cfg_t_wake);
    wire logic [CW-1:0] t_max = (CW'(cfg_t_wake_max) < t_min) ? t_min : CW'(cfg_t_wake_max);
    wire logic [CW-1:0] learned_scaled = CW'(learned_wake_lat) + ((CW'(learned_wake_lat) + CW'(1)) >> 1);
    wire logic [CW-1:0] t_wake = !ADAPTIVE_WAKE || learned_scaled < t_min ? t_min :
                                 learned_scaled > t_max ? t_max : learned_scaled;
    wire logic [CW-1:0] t_gap   = (cfg_t_gap == '0) ? CW'(1) : CW'(cfg_t_gap);
    wire logic [1:0]    n_last  = (cfg_attempts == 2'd0) ? 2'd0 : cfg_attempts - 2'd1;
    // The limit stays below the counter maximum so "limit + 1" always fits.
    wire logic [FW-1:0] limit   = (cfg_fail_limit == '0) ? FW'(1)
                                : (&cfg_fail_limit)      ? {{(FW-1){1'b1}}, 1'b0}
                                : cfg_fail_limit;

    // ------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------
    // Stop synthesis re-encoding this register, which can remove the
    // illegal-state recovery. Other tools need their own equivalent setting.
    (* fsm_encoding = "none" *)
    logic [7:0]    state;
    logic [7:0]    state_n;
    logic [1:0]    cls, cls_n;
    logic          lowv_n, dirty, dirty_n;
    logic [CW-1:0] timer, timer_n;
    logic [1:0]    attempt, attempt_n;
    logic          cpu_n, mem_n, per_n;
    logic          clr_pend, save_cause, wake_entry;
    logic          entry_armed;
    logic [4:0]    settle;
    wire logic     settled = (settle >= 5'(T_SETTLE));
    logic [TW-1:0] idle_count;
    wire logic [TW-1:0] idle_limit = cfg_idle_limit == '0 ? TW'(1) : cfg_idle_limit;
    wire logic [CW-1:0] wake_elapsed = timer + CW'(1);
    wire logic [TW-1:0] wake_sample = |wake_elapsed[CW-1:TW] ? {TW{1'b1}} : wake_elapsed[TW-1:0];

    wire logic [2:0] pend_set = {wdt_wake_req, ext_pulse, wake_evt};
    wire logic       pend     = |(wake_pend | pend_set);
    wire logic auto_idle_due = cfg_auto_idle_en && idle_ok && uart_ok && !quiet &&
                                !pend && idle_count >= idle_limit - TW'(1);

    // ENTERING: a warning turns a normal entry into a low-voltage entry
    // before any other rule is checked.
    wire logic       ent_lowv = lowv | warn;
    wire logic [1:0] ent_cls  = warn ? CLS_SLEEP : cls;
    wire logic       safe     = entry_armed & sleep_ack & quiet & ((ent_cls == CLS_IDLE) | uart_ok);

    // ">=" rather than "==" so a disturbed counter still times out.
    wire logic enter_to = (timer >= t_enter - CW'(1));
    // Cap every retry, not just attempt zero. CW includes two extra bits.
    wire logic [CW-1:0] wake_shifted = t_wake << attempt;
    wire logic [CW-1:0] attempt_timeout = ADAPTIVE_WAKE && wake_shifted > t_max ? t_max : wake_shifted;
    wire logic wake_to  = (timer >= attempt_timeout - CW'(1));
    wire logic gap_to   = (timer >= t_gap - CW'(1));

    // Class 00 requests are ignored. A valid request is held while
    // ACTIVE waits for the core's previous "quiesced" answer to clear.
    logic [1:0] sw_hold;
    wire logic sw_ok = sw_sleep_req &
                       (sw_sleep_class != CLS_NONE);

    wire logic [1:0] sw_cls = sw_ok ? sw_sleep_class : sw_hold;

    always_comb begin
        state_n         = state;
        cls_n           = cls;
        lowv_n          = lowv;
        dirty_n         = dirty;
        timer_n         = timer;
        attempt_n       = attempt;
        cpu_n           = clk_cpu_en;
        mem_n           = clk_mem_en;
        per_n           = clk_per_en;
        clr_pend        = 1'b0;
        save_cause      = 1'b0;
        wake_entry      = 1'b0;
        fail_inc        = 1'b0;
        fail_clr        = 1'b0;
        entry_abort_evt = 1'b0;
        wake_fail_evt   = 1'b0;
        forced_stop_evt = 1'b0;

        if (state == S_LOCKED) begin
            state_n = S_LOCKED;                                        // R0
        end else if (sys_rst && !(state == S_RST_REQ && dirty)) begin // R1
            wake_entry = 1'b1;
            dirty_n    = 1'b0;
        end else begin
            case (state)
                S_ACTIVE: begin
                    if (!settled) begin
                        state_n = S_ACTIVE;  // FIX 1: a late quiesced answer may still arrive
                    end else if (warn) begin                  // R2
                        state_n = S_ENTERING;
                        cls_n   = CLS_SLEEP;
                        lowv_n  = 1'b1;
                        timer_n = '0;
                    end else if (quiet) begin
                        state_n = S_ACTIVE;  // old answer still visible: wait
                    end else if (sw_cls != CLS_NONE || auto_idle_due) begin // R3
                        state_n = S_ENTERING;
                        cls_n   = (sw_cls != CLS_NONE) ? sw_cls : CLS_IDLE;
                        lowv_n  = 1'b0;
                        timer_n = '0;
                    end
                end

                S_ENTERING: begin
                    lowv_n = ent_lowv;
                    cls_n  = ent_cls;
                    if (pend && !ent_lowv) begin                       // R4
                        wake_entry = 1'b1;
                    end else if (safe) begin                           // R5
                        timer_n = '0;
                        cpu_n   = 1'b0;
                        if (ent_cls == CLS_IDLE) begin
                            state_n = S_IDLE;
                        end else begin
                            state_n = S_SLEEP;
                            mem_n   = 1'b0;
                            per_n   = 1'b0;
                        end
                    end else if (enter_to && !ent_lowv) begin          // R6
                        wake_entry      = 1'b1;
                        entry_abort_evt = 1'b1;
                    end else if (enter_to) begin                       // R7
                        // A warning does not authorize an unsafe gate.
                        // Request system reset; keep all currently enabled clocks
                        // running until the reset controller acknowledges assertion.
                        state_n         = S_RST_REQ;
                        timer_n         = '0;
                        dirty_n         = 1'b1;
                        entry_abort_evt = 1'b1;
                    end else begin
                        timer_n = timer + CW'(1);
                    end
                end

                S_IDLE: begin
                    if (warn) begin                                    // R8
                        state_n = S_ENTERING;
                        cls_n   = CLS_SLEEP;
                        lowv_n  = 1'b1;
                        timer_n = '0;
                    end else if (pend) begin                           // R9
                        wake_entry = 1'b1;
                    end
                end

                S_SLEEP: begin
                    if (warn) begin                                    // R10
                        lowv_n = 1'b1;
                    end else if (pend || lowv) begin
                        wake_entry = 1'b1;                            // R12
                    end
                end

                S_WAKE: begin
                    cpu_n   = 1'b1;
                    timer_n = timer + CW'(1);
                    if (warn && !sleep_ack) begin                      // R13
                        state_n   = S_ENTERING;
                        cls_n     = CLS_SLEEP;
                        lowv_n    = 1'b1;
                        timer_n   = '0;
                        attempt_n = '0;
                        cpu_n     = clk_cpu_en;
                    end else if (clk_cpu_en && res_ready && !sleep_ack) begin // R14
                        state_n    = S_ACTIVE;
                        timer_n    = '0;
                        attempt_n  = '0;
                        clr_pend   = 1'b1;
                        save_cause = 1'b1;
                        fail_clr   = 1'b1;
                    end else if (wake_to) begin
                        timer_n = '0;
                        cpu_n   = 1'b0;
                        mem_n   = 1'b0;
                        per_n   = 1'b0;
                        if (attempt < n_last) begin                    // R15
                            state_n = S_GAP;
                        end else begin
                            attempt_n     = '0;
                            clr_pend      = 1'b1;
                            save_cause    = 1'b1;
                            fail_inc      = 1'b1;
                            wake_fail_evt = 1'b1;
                            if (fail_cnt >= limit) begin               // R18
                                state_n = S_LOCKED;
                            end else if (fail_cnt == limit - FW'(1)) begin // R17
                                state_n = S_RST_REQ;
                            end else begin                             // R16
                                state_n = S_SLEEP;
                                cls_n   = CLS_SLEEP;
                            end
                        end
                    end
                end

                S_GAP: begin
                    if (warn) begin                                    // R19
                        state_n   = S_SLEEP;
                        cls_n     = CLS_SLEEP;
                        lowv_n    = 1'b1;
                        timer_n   = '0;
                        attempt_n = '0;
                    end else if (gap_to) begin                         // R20
                        state_n   = S_WAKE;
                        timer_n   = '0;
                        attempt_n = attempt + 2'd1;
                        mem_n     = 1'b1;
                        per_n     = 1'b1;
                    end else begin
                        timer_n = timer + CW'(1);
                    end
                end

                S_RST_REQ: begin
                    // Level, not edge: the reset may already be active.
                    if (sys_rst_active) begin                          // R21
                        if (dirty && warn) begin                       // R11
                            // Reset is now asserted. Hold reset for the warning
                            // interval; only now is it safe to stop the clocks.
                            forced_stop_evt = clk_cpu_en | clk_mem_en | clk_per_en;
                            cpu_n = 1'b0;
                            mem_n = 1'b0;
                            per_n = 1'b0;
                        end else begin
                            wake_entry = 1'b1;
                            dirty_n    = 1'b0;
                        end
                    end
                end

                default: begin  // illegal state: request reset before changing enables
                    state_n = S_RST_REQ;
                    dirty_n = 1'b0;
                end
            endcase
        end

        // Shared entry into WAKE, attempt 0 (R1, R4, R6, R9, R12, R21)
        if (wake_entry) begin
            state_n   = S_WAKE;
            lowv_n    = 1'b0;
            timer_n   = '0;
            attempt_n = '0;
            mem_n     = 1'b1;
            per_n     = 1'b1;
        end
    end

    always_ff @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            state       <= S_WAKE;
            cls         <= CLS_SLEEP;
            lowv        <= 1'b0;
            dirty       <= 1'b0;
            timer       <= '0;
            attempt     <= '0;
            clk_cpu_en  <= 1'b0;
            clk_mem_en  <= 1'b1;
            clk_per_en  <= 1'b1;
            wake_pend   <= '0;
            sw_hold     <= CLS_NONE;
            wake_cause  <= '0;
            wake_start  <= 1'b1;
            entry_armed <= 1'b0;
            settle      <= '0;
            halt_req    <= 1'b1;
            idle_count <= '0;
            learned_wake_lat <= '0;
        end else begin
            state       <= state_n;
            cls         <= cls_n;
            lowv        <= lowv_n;
            dirty       <= dirty_n;
            timer       <= timer_n;
            attempt     <= attempt_n;
            clk_cpu_en  <= cpu_n;
            clk_mem_en  <= mem_n;
            clk_per_en  <= per_n;
            // A new event wins over a clear in the same cycle.
            wake_pend   <= (wake_pend & ~wake_pend_clr & ~{3{clr_pend}}) | pend_set;
            sw_hold     <= ((state == S_ACTIVE) && (state_n == S_ACTIVE)) ? sw_cls : CLS_NONE;
            if (save_cause) wake_cause <= wake_pend;
            wake_start  <= wake_entry;
            settle      <= (state != S_ACTIVE) ? '0 : settled ? settle : settle + 5'd1;
            // FIX 2: its own flop. It crosses to clk_main, so it must not glitch.
            halt_req    <= (state_n != S_ACTIVE);
            // A low-voltage entry may begin on a stale quiesced answer, but
            // cannot accept that answer until the core has dropped it.
            if (state != S_ENTERING && state_n == S_ENTERING)
                entry_armed <= (state != S_ACTIVE) || !quiet;
            else if (state == S_ENTERING && !quiet)
                entry_armed <= 1'b1;
            if (state != S_ACTIVE || state_n != S_ACTIVE || !cfg_auto_idle_en ||
                !idle_ok || !uart_ok || quiet || pend)
                idle_count <= '0;
            else if (!(&idle_count))
                idle_count <= idle_count + TW'(1);
            // Learn successful attempt latency only; retain maximum until AON reset.
            if (ADAPTIVE_WAKE && fail_clr && wake_sample > learned_wake_lat)
                learned_wake_lat <= wake_sample;
        end
    end

    // ------------------------------------------------------------------
    // Outputs. One-hot state bits, so each is a flop or a small OR.
    // ------------------------------------------------------------------
    assign sleep_req   = (state == S_ENTERING) | (state == S_IDLE) |
                         (state == S_SLEEP)    | (state == S_LOCKED) |
                         ((state == S_RST_REQ) && dirty);
    assign pmu_rst_req = (state == S_RST_REQ);
    assign pmu_locked  = (state == S_LOCKED);
    assign sleep_hold  = sleep_req && (lowv || pmu_locked);

    always_comb begin
        if (!sleep_req)                           sleep_class = CLS_NONE;
        else if (sleep_hold)     sleep_class = CLS_HOLD;
        else                                      sleep_class = cls;

        // Keep the original external two-bit encoding. APB exposes all eight states.
        case (state)
            S_ACTIVE:   pmu_state_full = 3'd0;
            S_IDLE:     pmu_state_full = 3'd1;
            S_SLEEP:    pmu_state_full = 3'd2;
            S_WAKE:     pmu_state_full = 3'd3;
            S_ENTERING: pmu_state_full = 3'd4;
            S_GAP:      pmu_state_full = 3'd5;
            S_RST_REQ:  pmu_state_full = 3'd6;
            S_LOCKED:   pmu_state_full = 3'd7;
            default:    pmu_state_full = 3'd6;
        endcase
        case (state)
            S_ACTIVE:                      pmu_state = 2'b00;
            S_IDLE:                        pmu_state = 2'b01;
            S_ENTERING, S_SLEEP, S_LOCKED: pmu_state = 2'b10;
            default:                       pmu_state = 2'b11;
        endcase
    end

`ifdef FORMAL
    `include "pmu_props.svh"
`endif

endmodule

`default_nettype wire
