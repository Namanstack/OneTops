`timescale 1ns/1ps
// =============================================================================
// pgv_wake_timer.v -- shared prescaler + one-shot wake timer (v1.2 section 7)
// Status: COMPLETE v1 (tb/tb_wake_timer.v passes). Ports frozen.
//
// Prescaler: free-running, divides clk_aon by (PRESCALE+1) = 1..256.
//   tick = 1-cycle pulse every PRESCALE+1 clocks (PRESCALE=0 -> tick always 1).
//   The WDT counts these ticks too, so the prescaler always runs.
//
// One-shot timer (counts ticks):
//   starts on wt_restart (from PMU, sleep entry) or when firmware writes
//   CTRL = EN|START (0x3), only while EN=1. At PERIOD ticks: wake_evt pulse,
//   STATUS.EXPIRED=1 (sticky), timer stops. Writing EN=0 stops it at once.
//
// Registers (PADDR[7:0]):
//  0x00 WT_CTRL      [0] EN (RW, reset 0)   [1] START (write 1 = start, reads 0)
//  0x04 WT_PRESCALE  [7:0] divide-1 (RW, reset 0 = /1)
//  0x08 WT_PERIOD    [W-1:0] ticks (RW, saturates: 0 -> 1, > max -> max)
//  0x0C WT_STATUS    [0] EXPIRED (W1C)  [1] RUNNING (RO)
//  0x10 WT_COUNT     [W-1:0] (RO)
//  Other / misaligned offset -> PSLVERR.
// =============================================================================
`include "pgv_defines.vh"
module pgv_wake_timer #(
    parameter integer W = `PGV_TMR_W
)(
    input  wire        clk_aon,
    input  wire        rst_aon_n,

    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    input  wire        wt_restart,     // from PMU, pulse
    output reg         wake_evt,       // to PMU, pulse
    output wire        tick            // prescaled tick, to WDT
);
    localparam [W-1:0] W_MAX = {W{1'b1}};
    localparam [W-1:0] W_ONE = {{(W-1){1'b0}}, 1'b1};
`ifdef PGV_SMALL_TIMERS
    localparam [W-1:0] RST_PERIOD = 32;
`else
    localparam [W-1:0] RST_PERIOD = 'h00_8000;    // ~1 s at 32 kHz /1
`endif

    // ---------------- APB decode ----------------
    wire wr       = psel & penable & pwrite;
    wire rd       = psel & penable & ~pwrite;
    wire bad_addr = (paddr[7:2] > 6'd4) | (paddr[1:0] != 2'b00);
    wire wr_ok    = wr & ~bad_addr;
    wire ctrl_wr  = wr_ok & (paddr[7:2] == 6'd0);
    assign pready  = 1'b1;
    assign pslverr = psel & penable & bad_addr;

    // ---------------- registers ----------------
    reg         en;
    reg [7:0]   prescale;
    reg [W-1:0] period;
    reg         expired, running;
    reg [W-1:0] cnt;
    reg [7:0]   pre_cnt;

    // ---------------- prescaler ----------------
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n)                pre_cnt <= 8'd0;
        else if (pre_cnt >= prescale)  pre_cnt <= 8'd0;
        else                           pre_cnt <= pre_cnt + 1'b1;
    end
    assign tick = (pre_cnt >= prescale);

    // ---------------- control / timer ----------------
    wire start = (en & wt_restart) | (ctrl_wr & pwdata[1] & pwdata[0]);
    wire hit   = running & tick & (cnt >= period - W_ONE);

    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            en <= 1'b0; prescale <= 8'd0; period <= RST_PERIOD;
            expired <= 1'b0; running <= 1'b0; cnt <= {W{1'b0}}; wake_evt <= 1'b0;
        end else begin
            wake_evt <= 1'b0;

            // register writes
            if (wr_ok) case (paddr[7:2])
                6'd0: en <= pwdata[0];
                6'd1: prescale <= pwdata[7:0];
                6'd2: period <= (pwdata == 32'd0) ? W_ONE :
                                (pwdata > {{(32-W){1'b0}}, W_MAX}) ? W_MAX : pwdata[W-1:0];
                6'd3: if (pwdata[0]) expired <= 1'b0;                  // W1C
                default: ;
            endcase

            // timer
            if (ctrl_wr && !pwdata[0]) begin
                running <= 1'b0;                                        // EN=0 stops
            end else if (start) begin
                running <= 1'b1; cnt <= {W{1'b0}};                      // (re)start
            end else if (hit) begin
                running <= 1'b0; wake_evt <= 1'b1; expired <= 1'b1;     // event wins over W1C
            end else if (running && tick) begin
                cnt <= cnt + W_ONE;
            end
        end
    end

    // ---------------- read mux ----------------
    always @(*) begin
        prdata = 32'h0;
        if (rd && !bad_addr) case (paddr[7:2])
            6'd0: prdata = {31'h0, en};
            6'd1: prdata = {24'h0, prescale};
            6'd2: prdata = {{(32-W){1'b0}}, period};
            6'd3: prdata = {30'h0, running, expired};
            6'd4: prdata = {{(32-W){1'b0}}, cnt};
            default: prdata = 32'h0;
        endcase
    end
endmodule
