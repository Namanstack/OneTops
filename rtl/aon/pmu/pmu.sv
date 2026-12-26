`timescale 1ns/1ps
// PowerGuard-V Power Management Unit.
// Implements PMU_SPEC.md v0.2. Rule numbers (R0-R22) refer to section 5.
// Differences from v0.2, needed by the PowerGuard-V chip:
//   R0/R18  LOCKED is entered only from the lockout input. SYS owns the
//           lockout decision, so SAFE_STATE and the PMU can never disagree.
//   R17     every failure from the limit onwards requests a system reset.
//   R2/R3/R22 wait T_SETTLE cycles in ACTIVE, see "settled" below.
//   Wake-source enables and BOD_SLEEP_EN added (v1.2 checklist).
// Register access is outside this module: cfg_* inputs come from the AON
// registers, already in the clk_aon domain.
`default_nettype none

module pmu #(
    parameter int unsigned TW = 12,  // width of the timeout settings
    parameter int unsigned FW = 4,   // width of the failed-wake counter
    // Smallest T_WAKE. The chip sets it above the reset stretch, otherwise a
    // short setting would make every restart time out and end in LOCKED.
    parameter int unsigned T_WAKE_MIN = 2,
    // Longest halt_req -> core -> cpu_quiesced round trip in clk_aon cycles
    // (needs clk_main at least as fast as clk_aon).
    parameter int unsigned T_SETTLE = 12
) (
    input  wire logic          clk_aon,
    input  wire logic          rst_aon_n,

    // Settings. Out-of-range values are clamped here.
    input  wire logic [TW-1:0] cfg_t_enter,     // T_ENTER_MAX, min 1
    input  wire logic [TW-1:0] cfg_t_wake,      // T_WAKE, min T_WAKE_MIN
    input  wire logic [TW-1:0] cfg_t_gap,       // T_GAP, min 1
    input  wire logic [1:0]    cfg_attempts,    // wake attempts, 1 to 3
    input  wire logic [FW-1:0] cfg_fail_limit,  // 1 to 2^FW-2
    input  wire logic [1:0]    cfg_wake_en,     // {ext, timer}; the WDT wake is always on
    input  wire logic          cfg_bod_sleep,   // low voltage in ACTIVE forces a sleep

    // Firmware
    input  wire logic          sw_sleep_req,
    input  wire logic [1:0]    sw_sleep_class,
    input  wire logic [2:0]    wake_pend_clr,   // write 1 to clear

    // Asynchronous inputs, synchronised here
    input  wire logic          cpu_quiesced,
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
    input  wire logic [FW-1:0] fail_cnt,        // consecutive failed wakes
    input  wire logic          lockout,         // from SYS: stop for good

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
    output logic               forced_stop_evt
);

    if (T_WAKE_MIN < 2 || T_WAKE_MIN >= 2**TW) begin : g_bad_params
        $error("pmu: T_WAKE_MIN must be at least 2 and fit in TW bits");
    end

    localparam logic [1:0] CLS_NONE  = 2'b00;
    localparam logic [1:0] CLS_IDLE  = 2'b01;
    localparam logic [1:0] CLS_SLEEP = 2'b10;
    localparam logic [1:0] CLS_HOLD  = 2'b11;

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
    logic [2:0] quiet_ff;
    logic [1:0] uart_ff;
    logic [2:0] ext_ff;
    logic       sys_rst_q;

    always_ff @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            quiet_ff  <= '0;
            uart_ff   <= '0;
            ext_ff    <= '0;
            sys_rst_q <= 1'b1;
        end else begin
            quiet_ff  <= {quiet_ff[1:0], cpu_quiesced};
            uart_ff   <= {uart_ff[0], uart_idle};
            ext_ff    <= {ext_ff[1:0], ext_wake};
            sys_rst_q <= sys_rst_active;
        end
    end

    // Two samples in a row, so that if the two synchronisers settle one cycle
    // apart, a UART that has just become busy is still seen before "quiet".
    wire logic quiet     = quiet_ff[1] & quiet_ff[2];
    wire logic uart_ok   = uart_ff[1];
    wire logic ext_pulse = ext_ff[1] & ~ext_ff[2];
    wire logic sys_rst   = sys_rst_active & ~sys_rst_q;
    wire logic warn      = warn_sync & bod_ready;

    // ------------------------------------------------------------------
    // Clamped settings
    // ------------------------------------------------------------------
    // Two extra bits hold the longest attempt, T_WAKE * 4.
    localparam int unsigned CW = TW + 2;

    wire logic [CW-1:0] t_enter = (cfg_t_enter == '0) ? CW'(1) : CW'(cfg_t_enter);
    wire logic [CW-1:0] t_wake  = (cfg_t_wake < TW'(T_WAKE_MIN)) ? CW'(T_WAKE_MIN)
                                                             : CW'(cfg_t_wake);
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

    // A cancelled sleep can be so short that the core's "quiesced" answer to it
    // arrives after ACTIVE is reached. A new entry waits until any such answer
    // has passed, otherwise it could be taken as the answer to the new request.
    logic [4:0]    settle;
    wire logic     settled = (settle >= 5'(T_SETTLE));

    wire logic [2:0] pend_set = {wdt_wake_req, ext_pulse & cfg_wake_en[1], wake_evt & cfg_wake_en[0]};
    wire logic       pend     = |(wake_pend | pend_set);

    // ENTERING: a warning turns a normal entry into a low-voltage entry
    // before any other rule is checked.
    wire logic       ent_lowv = lowv | warn;
    wire logic [1:0] ent_cls  = warn ? CLS_SLEEP : cls;
    wire logic       safe     = sleep_ack & quiet & ((ent_cls == CLS_IDLE) | uart_ok);

    // ">=" rather than "==" so a disturbed counter still times out.
    wire logic enter_to = (timer >= t_enter - CW'(1));
    wire logic wake_to  = (timer >= (t_wake << attempt) - CW'(1));
    wire logic gap_to   = (timer >= t_gap - CW'(1));

    // Class 00 and 11 requests are ignored. A valid request is held while
    // ACTIVE waits for the core's previous "quiesced" answer to clear.
    logic [1:0] sw_hold;
    wire logic sw_ok = sw_sleep_req &
                       ((sw_sleep_class == CLS_IDLE) | (sw_sleep_class == CLS_SLEEP));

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

        if (lockout || state == S_LOCKED) begin                        // R0
            state_n   = S_LOCKED;
            timer_n   = '0;
            attempt_n = '0;
            cpu_n     = 1'b0;
            mem_n     = 1'b0;
            per_n     = 1'b0;
        end else if (sys_rst) begin                                    // R1
            wake_entry = 1'b1;
            dirty_n    = 1'b0;
        end else begin
            case (state)
                S_ACTIVE: begin
                    timer_n = '0;
                    if (!settled) begin
                        state_n = S_ACTIVE;
                    end else if (quiet) begin  // old answer still visible: wait
                        // A core stuck at "quiesced" must not block a
                        // low-voltage stop for ever.
                        if (warn && cfg_bod_sleep && !enter_to) begin
                            timer_n = timer + CW'(1);
                        end else if (warn && cfg_bod_sleep) begin      // R22
                            state_n         = S_SLEEP;
                            cls_n           = CLS_SLEEP;
                            lowv_n          = 1'b1;
                            dirty_n         = 1'b1;
                            forced_stop_evt = 1'b1;
                            cpu_n           = 1'b0;
                            mem_n           = 1'b0;
                            per_n           = 1'b0;
                        end
                    end else if (warn && cfg_bod_sleep) begin          // R2
                        state_n = S_ENTERING;
                        cls_n   = CLS_SLEEP;
                        lowv_n  = 1'b1;
                    end else if (sw_cls != CLS_NONE) begin             // R3
                        state_n = S_ENTERING;
                        cls_n   = sw_cls;
                        lowv_n  = 1'b0;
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
                        state_n         = S_SLEEP;
                        timer_n         = '0;
                        dirty_n         = 1'b1;
                        forced_stop_evt = 1'b1;
                        cpu_n           = 1'b0;
                        mem_n           = 1'b0;
                        per_n           = 1'b0;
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
                        if (dirty) begin                               // R11
                            state_n = S_RST_REQ;
                            lowv_n  = 1'b0;
                        end else begin                                 // R12
                            wake_entry = 1'b1;
                        end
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
                            if (fail_cnt >= limit - FW'(1)) begin      // R17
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
                        wake_entry = 1'b1;
                        dirty_n    = 1'b0;
                    end
                end

                default: begin  // illegal state: recover through a reset
                    state_n = S_RST_REQ;
                    cpu_n   = 1'b0;
                    mem_n   = 1'b0;
                    per_n   = 1'b0;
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
            settle      <= '0;
            wake_cause  <= '0;
            wake_start  <= 1'b1;
            halt_req    <= 1'b1;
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
            // Its own flop: it crosses to clk_main, so it must not glitch.
            halt_req    <= (state_n != S_ACTIVE);
        end
    end

    // ------------------------------------------------------------------
    // Outputs. One-hot state bits, so each is a flop or a small OR.
    // ------------------------------------------------------------------
    assign sleep_req   = (state == S_ENTERING) | (state == S_IDLE) |
                         (state == S_SLEEP)    | (state == S_LOCKED);
    assign pmu_rst_req = (state == S_RST_REQ);
    assign pmu_locked  = (state == S_LOCKED);

    always_comb begin
        if (!sleep_req)                           sleep_class = CLS_NONE;
        else if (lowv || (state == S_LOCKED))     sleep_class = CLS_HOLD;
        else                                      sleep_class = cls;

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
