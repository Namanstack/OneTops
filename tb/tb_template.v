// =============================================================================
// tb_template.v -- copy to tb/tb_<block>.v for every block
// Rule: a block is merged only when its testbench prints "RESULT: PASS".
// Run:  iverilog -g2005 -Wall -I ../rtl/include -o tb.vvp <rtl files> ../tb/tb_<block>.v
//       vvp -n tb.vvp
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_template;
    reg clk = 0, rst_n = 0;
    always #37 clk = ~clk;            // clk_aon-like

    // ---- APB helper signals (for AON blocks) ----
    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [7:0]  paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;

    // ---- Instantiate your block here ----
    // pgv_<block> dut (.clk_aon(clk), .rst_aon_n(rst_n), .psel(psel), ... );

    integer pass = 0, fail = 0;
    task check(input cond, input [8*48-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask

    // APB write / read: setup cycle, access cycle, wait for PREADY
    task apb_write(input [7:0] a, input [31:0] d);
        begin
            @(posedge clk); psel <= 1; pwrite <= 1; paddr <= a; pwdata <= d;
            @(posedge clk); penable <= 1;
            @(posedge clk); while (!pready) @(posedge clk);
            psel <= 0; penable <= 0; pwrite <= 0;
        end
    endtask
    task apb_read(input [7:0] a, output [31:0] d);
        begin
            @(posedge clk); psel <= 1; pwrite <= 0; paddr <= a;
            @(posedge clk); penable <= 1;
            @(posedge clk); while (!pready) @(posedge clk);
            d = prdata; psel <= 0; penable <= 0;
        end
    endtask

    initial begin
        $dumpfile("tb_template.vcd"); $dumpvars(0, tb_template);
        repeat (3) @(posedge clk); rst_n = 1;

        // ---- Your tests: one check() per behaviour in the v1.2 spec ----
        check(1'b1, "example check");

        $display("--------------------------------------------");
        $display("%0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
endmodule
