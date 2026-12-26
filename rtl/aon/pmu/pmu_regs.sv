`timescale 1ns/1ps
// PMU register block: APB3 slave in the clk_aon domain. See PMU_SPEC.md
// section 7. The bus bridge does the clock crossing and rejects byte and
// half-word accesses. Every access completes with no wait states.
`default_nettype none

module pmu_regs #(
    parameter int unsigned   TW = 12,
    parameter int unsigned   FW = 4,
    // Reset values are PLACEHOLDERS until the register-map owner sets them.
    parameter logic [TW-1:0] RST_T_ENTER    = 64,
    parameter logic [TW-1:0] RST_T_WAKE     = 150,
    parameter logic [TW-1:0] RST_T_GAP      = 4,
    parameter logic [1:0]    RST_ATTEMPTS   = 3,
    parameter logic [FW-1:0] RST_FAIL_LIMIT = 3
) (
    input  wire logic          clk_aon,
    input  wire logic          rst_aon_n,

    // APB3. psel is already decoded for this block; paddr is the offset.
    input  wire logic          psel,
    input  wire logic          penable,
    input  wire logic          pwrite,
    input  wire logic [7:0]    paddr,
    input  wire logic [31:0]   pwdata,
    output logic [31:0]        prdata,
    output wire logic          pready,
    output wire logic          pslverr,

    input  wire logic          cfg_lock,        // from AON_WR_LOCK

    // To the PMU
    output logic [TW-1:0]      cfg_t_enter,
    output logic [TW-1:0]      cfg_t_wake,
    output logic [TW-1:0]      cfg_t_gap,
    output logic [1:0]         cfg_attempts,
    output logic [FW-1:0]      cfg_fail_limit,
    output logic [1:0]         cfg_wake_en,     // {ext, timer}
    output logic               cfg_bod_sleep,
    output wire logic          sw_sleep_req,
    output wire logic [1:0]    sw_sleep_class,
    output wire logic [2:0]    wake_pend_clr,

    // From the PMU
    input  wire logic [1:0]    pmu_state,
    input  wire logic          pmu_locked,
    input  wire logic          lowv,
    input  wire logic [2:0]    wake_pend,
    input  wire logic [2:0]    wake_cause,
    input  wire logic [FW-1:0] fail_cnt,
    input  wire logic          entry_abort_evt,
    input  wire logic          wake_fail_evt,
    input  wire logic          forced_stop_evt,
    input  wire logic          woke_evt
);

    localparam logic [7:0] A_CTRL   = 8'h00;
    localparam logic [7:0] A_STATUS = 8'h04;
    localparam logic [7:0] A_PEND   = 8'h08;
    localparam logic [7:0] A_ENTER  = 8'h0C;
    localparam logic [7:0] A_WAKE   = 8'h10;
    localparam logic [7:0] A_RETRY  = 8'h14;
    localparam logic [7:0] A_WCTRL  = 8'h18;

    // What firmware wrote. The cfg_* outputs follow it only in ACTIVE.
    logic [TW-1:0] r_enter, r_wake, r_gap;
    logic [1:0]    r_attempts;
    logic [FW-1:0] r_limit;
    logic [1:0]    r_wake_en;
    logic          r_bod_sleep;
    logic [4:0]    sticky;   // {low voltage, woke, forced stop, wake fail, entry abort}

    wire logic access  = psel & penable;
    wire logic is_cfg  = (paddr == A_ENTER) | (paddr == A_WAKE) | (paddr == A_RETRY) |
                             (paddr == A_WCTRL);
    wire logic mapped  = is_cfg | (paddr == A_CTRL) | (paddr == A_STATUS) | (paddr == A_PEND);
    wire logic bad_cls = (paddr == A_CTRL) & pwdata[0] & (pwdata[2] == pwdata[1]); // 00 or 11
    wire logic err     = !mapped | (pwrite & ((is_cfg & cfg_lock) | bad_cls));
    wire logic wr      = access & pwrite & !err;

    assign pready  = 1'b1;
    assign pslverr = access & err;

    assign sw_sleep_req   = wr & (paddr == A_CTRL) & pwdata[0];
    assign sw_sleep_class = pwdata[2:1];
    assign wake_pend_clr  = (wr && (paddr == A_PEND)) ? pwdata[2:0] : 3'b000;

    wire logic [4:0] sticky_clr = (wr && (paddr == A_STATUS)) ? pwdata[12:8] : 5'b00000;
    wire logic [4:0] sticky_set = {lowv, woke_evt, forced_stop_evt, wake_fail_evt, entry_abort_evt};

    always_ff @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            r_enter        <= RST_T_ENTER;
            r_wake         <= RST_T_WAKE;
            r_gap          <= RST_T_GAP;
            r_attempts     <= RST_ATTEMPTS;
            r_limit        <= RST_FAIL_LIMIT;
            cfg_t_enter    <= RST_T_ENTER;
            cfg_t_wake     <= RST_T_WAKE;
            cfg_t_gap      <= RST_T_GAP;
            cfg_attempts   <= RST_ATTEMPTS;
            cfg_fail_limit <= RST_FAIL_LIMIT;
            r_wake_en      <= 2'b11;
            r_bod_sleep    <= 1'b1;
            cfg_wake_en    <= 2'b11;
            cfg_bod_sleep  <= 1'b1;
            sticky         <= '0;
        end else begin
            if (wr && (paddr == A_ENTER)) r_enter <= pwdata[TW-1:0];
            if (wr && (paddr == A_WAKE)) begin
                r_wake <= pwdata[TW-1:0];
                r_gap  <= pwdata[16 +: TW];
            end
            if (wr && (paddr == A_RETRY)) begin
                r_attempts <= pwdata[1:0];
                r_limit    <= pwdata[8 +: FW];
            end
            if (wr && (paddr == A_WCTRL)) begin
                r_wake_en   <= pwdata[1:0];
                r_bod_sleep <= pwdata[8];
            end
            if (pmu_state == 2'b00) begin  // ACTIVE
                cfg_t_enter    <= r_enter;
                cfg_t_wake     <= r_wake;
                cfg_t_gap      <= r_gap;
                cfg_attempts   <= r_attempts;
                cfg_fail_limit <= r_limit;
                cfg_wake_en    <= r_wake_en;
                cfg_bod_sleep  <= r_bod_sleep;
            end
            sticky <= (sticky & ~sticky_clr) | sticky_set;  // a new event wins
        end
    end

    always_comb begin
        prdata = '0;
        if (psel && !pwrite) begin
            case (paddr)
                A_STATUS: begin
                    prdata[1:0]      = pmu_state;
                    prdata[3]        = pmu_locked;
                    prdata[6:4]      = wake_cause;
                    prdata[12:8]     = sticky;
                    prdata[16 +: FW] = fail_cnt;
                end
                A_PEND:  prdata[2:0]      = wake_pend;
                A_ENTER: prdata[TW-1:0]   = r_enter;
                A_WAKE: begin
                    prdata[TW-1:0]        = r_wake;
                    prdata[16 +: TW]      = r_gap;
                end
                A_RETRY: begin
                    prdata[1:0]           = r_attempts;
                    prdata[8 +: FW]       = r_limit;
                end
                A_WCTRL: begin
                    prdata[1:0]           = r_wake_en;
                    prdata[8]             = r_bod_sleep;
                end
                default: prdata = '0;     // CTRL reads as zero
            endcase
        end
    end

    // Reserved write bits are ignored on purpose.
    wire logic unused_ok = &{1'b0, pwdata};

`ifdef FORMAL
    `include "pmu_regs_props.svh"
`endif

endmodule

`default_nettype wire
