`timescale 1ns/1ps
// =============================================================================
// pgv_apb_bridge.v -- core (clk_per) -> AON APB (clk_aon) bridge (v1.2 s.3)
// Status: COMPLETE v1 (tb/tb_apb_bridge.v passes at 1:1, 1:7, 1:1000,
//         and with clk_aon faster than clk_per). Ports frozen.
//
// Toggle (request/acknowledge) handshake, safe for any clock ratio:
//   Core side (clk_per):
//     1. word access arrives -> latch addr[11:0], wdata, we; flip req_tgl;
//        keep ready = 0 (core is held by the DBUS protocol)
//     2. ack_tgl comes back through 2 flops -> ready = 1 for one cycle with
//        rdata / err (the AON side holds them stable)
//   AON side (clk_aon):
//     req_tgl through 2 flops -> copy the holding registers (stable for
//     >= 2 clk_aon cycles), do one APB transfer (SETUP, ACCESS, wait
//     PREADY), latch PRDATA / PSLVERR, flip ack_tgl.
//
// Errors (err = 1 with ready):
//   SUBWORD  be != 4'hF or addr[1:0] != 0: not forwarded at all
//   BAD_ADDR the AON side answered PSLVERR (no slave / bad offset)
//   TIMEOUT  no answer within TIMEOUT clk_per cycles (e.g. clk_aon stopped).
//            The late answer, if it ever comes, is thrown away; the next
//            access waits for it first (so the AON side is never overrun).
// err_flags are sticky until rst_sys_n: [0] SUBWORD [1] BAD_ADDR [2] TIMEOUT
//
// Reset note: if rst_sys_n hits during a transfer, the AON side finishes it
// from its own copy of the registers, so no half-written AON register.
// =============================================================================
`include "pgv_defines.vh"
module pgv_apb_bridge #(
    parameter [19:0] TIMEOUT = 20'hF_FFFF          // clk_per cycles
)(
    // Core side (clk_per, rst_sys_n) -- DBUS slave protocol (see pgv_bus.v)
    input  wire        clk_per,
    input  wire        rst_sys_n,
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  be,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output reg  [31:0] rdata,
    output reg         err,
    output wire [2:0]  err_flags,      // sticky: [0] SUBWORD [1] BAD_ADDR [2] TIMEOUT

    // AON side (clk_aon, rst_aon_n) -- APB master
    input  wire        clk_aon,
    input  wire        rst_aon_n,
    output reg         psel,
    output reg         penable,
    output reg         pwrite,
    output reg  [11:0] paddr,
    output reg  [31:0] pwdata,
    input  wire [31:0] prdata,
    input  wire        pready,
    input  wire        pslverr
);
    // =========================================================================
    // Core side
    // =========================================================================
    reg        req_tgl;                 // flips once per forwarded access
    reg [11:0] h_addr;                  // holding registers (stable while busy)
    reg [31:0] h_wdata;
    reg        h_we;
    reg        busy;                    // waiting for this access's answer
    reg [19:0] tmo;
    reg        f_sub, f_bad, f_tmo;

    wire [31:0] a_rdata;                // from AON side, stable when ack seen
    wire        a_err;
    wire        ack_tgl;
    wire        ack_s;                  // ack_tgl synced to clk_per
    pgv_sync2 u_s_ack (.clk(clk_per), .rst_n(rst_sys_n), .d(ack_tgl), .q(ack_s));

    wire subword  = (be != 4'hF) | (addr[1:0] != 2'b00);
    wire aon_idle = (ack_s == req_tgl);          // no older answer outstanding

    always @(posedge clk_per or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            req_tgl <= 1'b0; h_addr <= 12'h0; h_wdata <= 32'h0; h_we <= 1'b0;
            busy <= 1'b0; tmo <= 20'd0;
            ready <= 1'b0; rdata <= 32'h0; err <= 1'b0;
            f_sub <= 1'b0; f_bad <= 1'b0; f_tmo <= 1'b0;
        end else begin
            ready <= 1'b0; err <= 1'b0; rdata <= 32'h0;
            if (ready) begin
                // answer given this cycle; the core drops or changes req now
            end else if (!busy) begin
                if (req && subword) begin
                    ready <= 1'b1; err <= 1'b1; f_sub <= 1'b1;
                end else if (req && aon_idle) begin
                    h_addr  <= addr[11:0];
                    h_wdata <= wdata;
                    h_we    <= we;
                    req_tgl <= ~req_tgl;
                    busy    <= 1'b1;
                    tmo     <= 20'd0;
                end else if (req) begin                  // old answer still due
                    if (tmo >= TIMEOUT) begin
                        ready <= 1'b1; err <= 1'b1; f_tmo <= 1'b1; tmo <= 20'd0;
                    end else tmo <= tmo + 20'd1;
                end
            end else begin
                if (ack_s == req_tgl) begin              // answer arrived
                    busy  <= 1'b0;
                    ready <= 1'b1;
                    rdata <= a_rdata;
                    err   <= a_err;
                    if (a_err) f_bad <= 1'b1;
                end else if (tmo >= TIMEOUT) begin
                    busy  <= 1'b0;                       // give up; ack ignored later
                    ready <= 1'b1;
                    err   <= 1'b1;
                    f_tmo <= 1'b1;
                end else begin
                    tmo <= tmo + 20'd1;
                end
            end
        end
    end
    assign err_flags = {f_tmo, f_bad, f_sub};

    // =========================================================================
    // AON side
    // =========================================================================
    wire req_s;
    pgv_sync2 u_s_req (.clk(clk_aon), .rst_n(rst_aon_n), .d(req_tgl), .q(req_s));

    reg        seen;                    // last req value handled (= ack_tgl)
    reg [31:0] r_rdata;
    reg        r_err;

    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            seen <= 1'b0; psel <= 1'b0; penable <= 1'b0; pwrite <= 1'b0;
            paddr <= 12'h0; pwdata <= 32'h0; r_rdata <= 32'h0; r_err <= 1'b0;
        end else if (!psel) begin
            if (req_s != seen) begin                     // SETUP phase
                psel   <= 1'b1;
                pwrite <= h_we;                          // stable: changed >= 2 clk_aon ago
                paddr  <= h_addr;
                pwdata <= h_wdata;
            end
        end else if (!penable) begin                     // ACCESS phase
            penable <= 1'b1;
        end else if (pready) begin                       // transfer done
            psel    <= 1'b0;
            penable <= 1'b0;
            r_rdata <= pwrite ? 32'h0 : prdata;
            r_err   <= pslverr;
            seen    <= ~seen;                            // = ack
        end
    end
    assign ack_tgl = seen;
    assign a_rdata = r_rdata;
    assign a_err   = r_err;
endmodule
