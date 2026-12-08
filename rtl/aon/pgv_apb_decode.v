`timescale 1ns/1ps
// =============================================================================
// pgv_apb_decode.v -- AON APB decoder: one master, five slaves (v1.2 s.3)
// Owner: Sanskriti.   Status: COMPLETE
// PADDR[11:8]: 0 PMU, 1 WDT, 2 BOD, 3 WT, 4 SYS. Anything else -> PSLVERR.
// =============================================================================
`include "pgv_defines.vh"
module pgv_apb_decode (
    input  wire        psel,
    input  wire [11:0] paddr,
    output wire        prdy,
    output wire [31:0] prd,
    output wire        perr,

    output wire        sel_pmu, sel_wdt, sel_bod, sel_wt, sel_sys,
    input  wire [31:0] rd_pmu, rd_wdt, rd_bod, rd_wt, rd_sys,
    input  wire        rdy_pmu, rdy_wdt, rdy_bod, rdy_wt, rdy_sys,
    input  wire        err_pmu, err_wdt, err_bod, err_wt, err_sys
);
    wire [3:0] s = paddr[11:8];
    assign sel_pmu = psel & (s == `PGV_APB_PMU);
    assign sel_wdt = psel & (s == `PGV_APB_WDT);
    assign sel_bod = psel & (s == `PGV_APB_BOD);
    assign sel_wt  = psel & (s == `PGV_APB_WT);
    assign sel_sys = psel & (s == `PGV_APB_SYS);
    wire none = psel & ~(sel_pmu | sel_wdt | sel_bod | sel_wt | sel_sys);

    assign prd  = sel_pmu ? rd_pmu : sel_wdt ? rd_wdt : sel_bod ? rd_bod :
                  sel_wt  ? rd_wt  : sel_sys ? rd_sys : 32'h0;
    assign prdy = sel_pmu ? rdy_pmu : sel_wdt ? rdy_wdt : sel_bod ? rdy_bod :
                  sel_wt  ? rdy_wt  : sel_sys ? rdy_sys : 1'b1;
    assign perr = none | (sel_pmu & err_pmu) | (sel_wdt & err_wdt) | (sel_bod & err_bod) |
                  (sel_wt & err_wt) | (sel_sys & err_sys);
endmodule
