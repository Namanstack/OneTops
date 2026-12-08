`timescale 1ns/1ps
// =============================================================================
// bod_digital.v -- PLACEHOLDER ONLY
// Owner: Bharat.   >>> REPLACE THIS FILE with your tested bod_digital.v <<<
// (the one from bod_block.zip: 33/33 tests + formal proof).
// Ports below match that file exactly, so the swap needs no other change.
// This placeholder is a simplified model just so the chip compiles.
// =============================================================================
module bod_digital #(
    parameter integer N_HOLD = 256,
    parameter integer HOLD_W = 16
)(
    input  wire       clk_aon,
    input  wire       rst_aon_n,
    input  wire       rst_por_n,
    input  wire       test_mode,
    input  wire       vok_warn,       // 1 = OK, 0 = warning
    input  wire       vok_crit,       // 1 = OK, 0 = critical
    input  wire       warn_en,
    input  wire [7:0] n_low,
    input  wire [7:0] m_high,
    input  wire       warn_seen_clr,
    input  wire       crit_seen_clr,
    output wire       warn_sync,
    output reg        bod_ready,
    output wire       crit_ok_held,
    output reg        warn_seen,
    output reg        crit_seen
);
    wire vw_s;
    pgv_sync2 #(.RST_VAL(1'b1)) u_sw (.clk(clk_aon), .rst_n(rst_aon_n), .d(vok_warn), .q(vw_s));
    assign warn_sync = warn_en & ~vw_s;
    always @(posedge clk_aon or negedge rst_aon_n)
        if (!rst_aon_n) begin bod_ready <= 1'b0; warn_seen <= 1'b0; end
        else begin
            bod_ready <= 1'b1;
            if (warn_seen_clr)  warn_seen <= 1'b0;
            else if (warn_sync) warn_seen <= 1'b1;
        end

    reg [HOLD_W-1:0] hold;
    reg              held;
    wire crit_clr_n = rst_por_n & (vok_crit | test_mode);
    always @(posedge clk_aon or negedge crit_clr_n)
        if (!crit_clr_n) begin hold <= 0; held <= 1'b0; end
        else if (!held) begin
            if (hold == N_HOLD - 1) held <= 1'b1;
            else                    hold <= hold + 1'b1;
        end
    assign crit_ok_held = held;

    always @(posedge clk_aon or negedge rst_por_n)
        if (!rst_por_n) crit_seen <= 1'b0;
        else if (crit_seen_clr) crit_seen <= 1'b0;
        else if (!vok_crit) crit_seen <= 1'b1;   // simplified (no sync)
endmodule
