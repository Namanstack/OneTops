`timescale 1ns/1ps
// =============================================================================
// pgv_bod_apb.v -- BOD register wrapper around bod_digital (v1.2 section 2)
// Owner: Bharat.   Status: STARTER (complete logic; check offsets vs sheet)
//
// Offset  Register    Bits
//  0x00   BOD_CTRL    [0] WARN_EN (RW, reset 1)   [1] LOCK (RW1S, until reset)
//  0x04   BOD_FILTER  [7:0] N_LOW (RW, reset 4)   [15:8] M_HIGH (RW, reset 16)
//  0x08   BOD_STATUS  [0] WARN  [1] READY  [2] CRIT_OK_HELD (RO)
//                     [3] WARN_SEEN (W1C)  [4] CRIT_SEEN (W1C)
//  0x0C   reserved    (was BOD_HOLD; N_HOLD is now a parameter) reads 0
//
// Writes to CTRL/FILTER are ignored when LOCK=1 or aon_lock=1.
// TODO(owner):
//   [ ] Confirm offsets and reset values against the register-map Sheet
//   [ ] tb/tb_bod_apb.v: lock, W1C, bad address -> PSLVERR
// =============================================================================
`include "pgv_defines.vh"
module pgv_bod_apb #(
    parameter integer N_HOLD = 256
)(
    input  wire        clk_aon,
    input  wire        rst_aon_n,
    input  wire        rst_por_n,
    input  wire        test_mode,

    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    input  wire        aon_lock,       // global AON_WR_LOCK from SYS
    input  wire        vok_warn,       // pin
    input  wire        vok_crit,       // pin

    output wire        warn_sync,      // -> PMU
    output wire        bod_ready,      // -> PMU
    output wire        crit_ok_held,   // -> reset controller, SYS
    output wire        crit_seen       // -> SYS (POR-only)
);
    reg       warn_en, lock;
    reg [7:0] n_low, m_high;
    wire      warn_seen;

    wire wr = psel & penable & pwrite;
    wire rd = psel & penable & ~pwrite;
    wire bad_addr = (paddr[7:2] > 6'd3) | (paddr[1:0] != 2'b00);
    wire cfg_ok   = ~lock & ~aon_lock;

    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            warn_en <= 1'b1; lock <= 1'b0;
            n_low   <= 8'd4; m_high <= 8'd16;
        end else if (wr && !bad_addr) begin
            case (paddr[3:2])
                2'd0: begin
                    if (cfg_ok) warn_en <= pwdata[0];
                    if (pwdata[1]) lock <= 1'b1;          // set-only
                end
                2'd1: if (cfg_ok) begin n_low <= pwdata[7:0]; m_high <= pwdata[15:8]; end
                default: ;
            endcase
        end
    end

    // W1C pulses
    wire st_wr         = wr & ~bad_addr & (paddr[3:2] == 2'd2);
    wire warn_seen_clr = st_wr & pwdata[3];
    wire crit_seen_clr = st_wr & pwdata[4];

    bod_digital #(.N_HOLD(N_HOLD)) u_bod (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n), .rst_por_n(rst_por_n),
        .test_mode(test_mode), .vok_warn(vok_warn), .vok_crit(vok_crit),
        .warn_en(warn_en), .n_low(n_low), .m_high(m_high),
        .warn_seen_clr(warn_seen_clr), .crit_seen_clr(crit_seen_clr),
        .warn_sync(warn_sync), .bod_ready(bod_ready), .crit_ok_held(crit_ok_held),
        .warn_seen(warn_seen), .crit_seen(crit_seen));

    always @(*) begin
        prdata = 32'h0;
        if (rd && !bad_addr) case (paddr[3:2])
            2'd0: prdata = {30'h0, lock, warn_en};
            2'd1: prdata = {16'h0, m_high, n_low};
            2'd2: prdata = {27'h0, crit_seen, warn_seen, crit_ok_held, bod_ready, warn_sync};
            default: prdata = 32'h0;
        endcase
    end
    assign pready  = 1'b1;
    assign pslverr = psel & penable & bad_addr;
endmodule
