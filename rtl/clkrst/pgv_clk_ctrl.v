`timescale 1ns/1ps
// =============================================================================
// pgv_clk_ctrl.v -- three clock gates for the switchable region (v1.2 s.8)
// Owner: PMU owner.  Status: COMPLETE (small, no stub needed)
// The PMU enables live in clk_aon, so each is 2-FF synced into clk_main
// before it reaches its ICG.
// =============================================================================
module pgv_clk_ctrl (
    input  wire clk_main,
    input  wire rst_main_n,   // released with rst_sys_n (clk_main domain)
    input  wire test_mode,
    input  wire cpu_en,       // from PMU (clk_aon domain)
    input  wire mem_en,
    input  wire per_en,
    output wire clk_cpu,
    output wire clk_mem,
    output wire clk_per
);
    // Reset value 1: clocks run during reset so rst_sys_n release can sync
    wire cpu_en_s, mem_en_s, per_en_s;
    pgv_sync2 #(.RST_VAL(1'b1)) u_s_cpu (.clk(clk_main), .rst_n(rst_main_n), .d(cpu_en), .q(cpu_en_s));
    pgv_sync2 #(.RST_VAL(1'b1)) u_s_mem (.clk(clk_main), .rst_n(rst_main_n), .d(mem_en), .q(mem_en_s));
    pgv_sync2 #(.RST_VAL(1'b1)) u_s_per (.clk(clk_main), .rst_n(rst_main_n), .d(per_en), .q(per_en_s));

    pgv_icg u_icg_cpu (.clk(clk_main), .en(cpu_en_s), .test_en(test_mode), .gclk(clk_cpu));
    pgv_icg u_icg_mem (.clk(clk_main), .en(mem_en_s), .test_en(test_mode), .gclk(clk_mem));
    pgv_icg u_icg_per (.clk(clk_main), .en(per_en_s), .test_en(test_mode), .gclk(clk_per));
endmodule
