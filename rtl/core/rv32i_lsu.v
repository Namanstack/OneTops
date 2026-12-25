`timescale 1ns/1ps
// =============================================================================
// rv32i_lsu.v -- Load/Store Unit on the PowerGuard-V DBUS (req / ready)
//
// DBUS protocol (pgv_bus.v): master holds req, we, be, addr, wdata stable
// until ready = 1. rdata / err are valid in the ready cycle.
//   * At most 1 transaction (the X stage holds the instruction until ready).
//   * Misaligned LW/SW (addr[1:0]!=0) or LH/SH (addr[0]!=0): no bus request,
//     misaligned flag instead.
//   * Stores also wait for ready, so a bus error is reported on the exact
//     faulting store.
//   * Store data is replicated on all byte lanes; be selects the lanes.
// =============================================================================
module rv32i_lsu (
    input  wire        req_valid,       // X holds a load/store that may go out
    input  wire        is_store,
    input  wire [2:0]  funct3,
    input  wire [31:0] eff_addr,
    input  wire [31:0] store_data,

    output wire        misaligned,      // request blocked: address not aligned
    output wire        lsu_stall,       // X must wait
    output wire        lsu_busy,        // a bus transaction is open
    output wire        lsu_done,        // ready seen this cycle
    output wire        lsu_bus_err,     // ready with err this cycle
    output reg  [31:0] load_rdata,      // sign/zero extended, valid with lsu_done

    output wire        dbus_req,
    output wire        dbus_we,
    output reg  [3:0]  dbus_be,
    output wire [31:0] dbus_addr,
    output reg  [31:0] dbus_wdata,
    input  wire [31:0] dbus_rdata,
    input  wire        dbus_ready,
    input  wire        dbus_err
);
    wire [1:0] size = funct3[1:0];       // 00 byte, 01 half, 10 word
    assign misaligned = req_valid &&
                        (((size == 2'b10) && (eff_addr[1:0] != 2'b00)) ||
                         ((size == 2'b01) && (eff_addr[0]   != 1'b0)));

    assign dbus_req  = req_valid && !misaligned;
    assign dbus_we   = is_store;
    assign dbus_addr = {eff_addr[31:2], 2'b00};

    always @(*) begin
        case (size)
            2'b00: begin
                dbus_be    = 4'b0001 << eff_addr[1:0];
                dbus_wdata = {4{store_data[7:0]}};
            end
            2'b01: begin
                dbus_be    = eff_addr[1] ? 4'b1100 : 4'b0011;
                dbus_wdata = {2{store_data[15:0]}};
            end
            default: begin
                dbus_be    = 4'b1111;
                dbus_wdata = store_data;
            end
        endcase
    end

    wire [7:0]  sel_byte = (eff_addr[1:0] == 2'b00) ? dbus_rdata[7:0]   :
                           (eff_addr[1:0] == 2'b01) ? dbus_rdata[15:8]  :
                           (eff_addr[1:0] == 2'b10) ? dbus_rdata[23:16] :
                                                      dbus_rdata[31:24];
    wire [15:0] sel_half = eff_addr[1] ? dbus_rdata[31:16] : dbus_rdata[15:0];

    always @(*) begin
        case (funct3)
            3'b000:  load_rdata = {{24{sel_byte[7]}},  sel_byte};   // LB
            3'b001:  load_rdata = {{16{sel_half[15]}}, sel_half};   // LH
            3'b100:  load_rdata = {24'd0, sel_byte};                 // LBU
            3'b101:  load_rdata = {16'd0, sel_half};                 // LHU
            default: load_rdata = dbus_rdata;                        // LW
        endcase
    end

    assign lsu_busy    = dbus_req;
    assign lsu_done    = dbus_req && dbus_ready;
    assign lsu_bus_err = lsu_done && dbus_err;
    assign lsu_stall   = dbus_req && !dbus_ready;
endmodule
