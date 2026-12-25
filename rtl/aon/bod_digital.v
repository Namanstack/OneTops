`timescale 1ns/1ps
// bod_digital.v -- Brown-out detector, digital part
// Review fixes (Dec 2026):
//   * crit_seen: 'held' falls asynchronously, so it is 2-FF synced before
//     the falling-edge detect (no metastable flag).
//   * hold counter width grows with N_HOLD (HOLD_W is now a minimum), so a big
//     N_HOLD can never leave the chip stuck in reset.
module bod_digital #(
    parameter integer N_HOLD = 256,   // clocks voltage must stay good before restart
    parameter integer HOLD_W = 16     // minimum bits in the hold counter
)(
    // ---- clock and resets ----
    input  wire       clk_aon,        // always-on clock (heartbeat)
    input  wire       rst_aon_n,      // reset for the warning part
    input  wire       rst_por_n,      // reset only at power-on
    input  wire       test_mode,      // chip testing mode

    // ---- from outside the chip ----
    input  wire       vok_warn,       // 1 = OK, 0 = voltage low
    input  wire       vok_crit,       // 1 = OK, 0 = voltage critical

    // ---- settings from firmware ----
    input  wire       warn_en,        // 1 = warning turned on
    input  wire [7:0] n_low,          // clocks low before warning
    input  wire [7:0] m_high,         // clocks high before clearing warning
    input  wire       warn_seen_clr,  // pulse: clear warn_seen
    input  wire       crit_seen_clr,  // pulse: clear crit_seen

    // ---- outputs ----
    output wire       warn_sync,
    output wire       bod_ready,
    output wire       crit_ok_held,
    output wire       warn_seen,
    output wire       crit_seen
);

    // =========================================================
    // STEP 3: 2-flop synchronizer for vok_warn
    // =========================================================
    reg vw_meta;   // flip-flop 1: may be "confused" for a moment
    reg vw_s;      // flip-flop 2: clean, safe copy of vok_warn

    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            vw_meta <= 1'b1;      // reset to 1 = "voltage OK"
            vw_s    <= 1'b1;
        end else begin
            vw_meta <= vok_warn;  // copy the pin
            vw_s    <= vw_meta;   // copy flip-flop 1
        end
    end

    // =========================================================
    // STEP 4: glitch filter (count how long vw_s stays the same)
    // =========================================================
    // A setting of 0 is treated as 1, so the filter can never be turned off
    wire [7:0] n_eff = (n_low  == 8'd0) ? 8'd1 : n_low;
    wire [7:0] m_eff = (m_high == 8'd0) ? 8'd1 : m_high;

    reg       vw_d;        // vw_s one clock ago (to see a change)
    reg [7:0] run;         // clocks in a row that vw_s kept its value
    reg       warn_r;      // the filtered warning
    reg       ready_r;     // 1 after the filter's first decision

    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            vw_d    <= 1'b1;
            run     <= 8'd0;
            warn_r  <= 1'b0;
            ready_r <= 1'b0;
        end else begin
            vw_d <= vw_s;

            // count: restart on a change, otherwise add 1 (stop at 255)
            if (vw_s != vw_d)       run <= 8'd1;
            else if (run != 8'hFF)  run <= run + 1'b1;

            // decide
            if (vw_d == 1'b0 && run >= n_eff) begin
                warn_r  <= 1'b1;          // low long enough  -> warning
                ready_r <= 1'b1;
            end else if (vw_d == 1'b1 && run >= m_eff) begin
                warn_r  <= 1'b0;          // high long enough -> clear
                ready_r <= 1'b1;
            end
        end
    end

    assign warn_sync = warn_en & warn_r;
    assign bod_ready = ready_r;

    // =========================================================
    // STEP 5: hold counter -- wait until vok_crit has been good
    //         for N_HOLD clocks before saying "safe to restart"
    // =========================================================
    // Treat N_HOLD = 0 as 1
    localparam integer NH  = (N_HOLD < 1) ? 1 : N_HOLD;
    localparam integer NHW = $clog2(NH + 1);
    localparam integer HW  = (HOLD_W > NHW) ? HOLD_W : NHW;   // counter width
    localparam integer  NH_M1   = NH - 1;
    localparam [HW-1:0] NH_LAST = NH_M1[HW-1:0];

    // 0 at power-on reset OR while voltage is critical (fast brake).
    // test_mode: ignore vok_crit so chip testing is not disturbed.
    wire crit_clr_n = rst_por_n & (vok_crit | test_mode);

    // 2 flip-flops: the "voltage is back" news reaches our clock safely
    reg ok_meta, ok_s;
    always @(posedge clk_aon or negedge crit_clr_n) begin
        if (!crit_clr_n) begin
            ok_meta <= 1'b0;
            ok_s    <= 1'b0;
        end else begin
            ok_meta <= 1'b1;
            ok_s    <= ok_meta;
        end
    end

    // Count clocks while the voltage stays good
    reg [HW-1:0]     hold_cnt;
    reg              held;     // 1 = good for N_HOLD clocks
    always @(posedge clk_aon or negedge crit_clr_n) begin
        if (!crit_clr_n) begin
            hold_cnt <= {HW{1'b0}};       // all bits 0
            held     <= 1'b0;             // instantly "not safe"
        end else if (ok_s && !held) begin
            if (hold_cnt == NH_LAST) held     <= 1'b1;
            else                    hold_cnt <= hold_cnt + 1'b1;
        end
    end

    assign crit_ok_held = held;

    // =========================================================
    // STEP 6: sticky flags -- remember that something happened
    // =========================================================

    // warn_seen: set by a warning, cleared by firmware (W1C)
    reg warn_seen_r;
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n)          warn_seen_r <= 1'b0;
        else if (warn_sync)      warn_seen_r <= 1'b1;   // event wins
        else if (warn_seen_clr)  warn_seen_r <= 1'b0;
    end

    // crit_seen: set when "held" falls 1 -> 0 (a critical drop).
    // Reset ONLY by power-on, so the critical reset cannot erase it.
    // 'held' drops asynchronously -> 2-FF sync before the edge detect.
    reg [1:0] held_s;
    reg held_d;
    reg crit_seen_r;
    always @(posedge clk_aon or negedge rst_por_n) begin
        if (!rst_por_n) begin
            held_s      <= 2'b00;
            held_d      <= 1'b0;
            crit_seen_r <= 1'b0;
        end else begin
            held_s <= {held_s[0], held};
            held_d <= held_s[1];
            if (held_d && !held_s[1]) crit_seen_r <= 1'b1;   // event wins
            else if (crit_seen_clr) crit_seen_r <= 1'b0;
        end
    end

    assign warn_seen = warn_seen_r;
    assign crit_seen = crit_seen_r;

endmodule
