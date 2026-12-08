`timescale 1ns/1ps
// =============================================================================
// pgv_icg.v -- integrated clock gate (v1.2 section 8)
// Simulation / fallback model: latch transparent while clk is LOW, then AND.
// For synthesis, replace the body with the SCL library ICG cell.
// =============================================================================
module pgv_icg (
    input  wire clk,
    input  wire en,        // must be synchronous to clk
    input  wire test_en,   // test_mode: force clock on
    output wire gclk
);
    reg en_lat;
    always @(*) begin
        if (!clk) en_lat = en | test_en;   // latch
    end
    assign gclk = clk & en_lat;
endmodule
