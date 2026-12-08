`timescale 1ns/1ps
// =============================================================================
// pgv_sync2.v -- 2-flop synchronizer for ONE level signal (v1.2 section 3)
// Use only for single-bit, slowly changing level signals.
// Never use it on a bus: multi-bit values need the handshake bridge.
// =============================================================================
module pgv_sync2 #(
    parameter RST_VAL = 1'b0          // value while in reset
)(
    input  wire clk,
    input  wire rst_n,
    input  wire d,                    // asynchronous input
    output wire q                     // synchronized to clk
);
    reg s1, s2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1 <= RST_VAL;
            s2 <= RST_VAL;
        end else begin
            s1 <= d;
            s2 <= s1;
        end
    end
    assign q = s2;
endmodule
