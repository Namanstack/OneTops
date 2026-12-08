`timescale 1ns/1ps
// =============================================================================
// pgv_sys.v -- SYS registers + POR-reset-only AON domain (v1.2 s.7, s.8)
// Owner: Vijaykumar.   Status: STARTER (works; confirm offsets vs Sheet)
//
// Offset Register        Bits                                  Reset domain
//  0x00  RST_CAUSE       [4:0] POR CRIT WDT PMU SW (W1C)        POR-only
//  0x04  SYS_FAIL        [7:0] FAIL_CNT (RO) [8] LOCKOUT (RO)   POR-only
//                        write [31]=1 -> clear FAIL_CNT (not lockout)
//  0x08  SYS_BOOT        [0] VALID (RW)                         POR-only
//  0x0C  SYS_SWRST       write PGV_SWRST_KEY -> system reset    -
//  0x10  AON_WR_LOCK     write PGV_AON_LOCK_KEY -> [0]=1        rst_aon_n
//  0x14  CORE_FAULT      [0] FAULT [3:1] CAUSE (RO)             rst_aon_n
//  0x18  DBG_CTRL        [0] dbg[3]: 0 core_fault, 1 heartbeat  rst_aon_n
//  0x1C  LOCKOUT_LIMIT   [3:0] (RW, reset 4, locked)            POR-only
//
// TODO(owner):
//   [ ] APB_STATUS / APB_ERR_ADDR from the bridge (flags cross by 2-FF)
//   [ ] Confirm offsets, then generate regs.vh / regs.h from the Sheet
//   [ ] tb/tb_sys.v: POR-only regs survive WDT and vok_crit resets
// =============================================================================
`include "pgv_defines.vh"
module pgv_sys (
    input  wire        clk_aon,
    input  wire        rst_por_n,
    input  wire        rst_aon_n,

    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    input  wire [4:0]  rst_cause_set,   // pulses from reset controller
    input  wire        crit_ok_held,    // from BOD
    input  wire        fail_pulse,      // from PMU (WAKE_FAIL)
    input  wire        sys_rst_active,  // from reset controller
    input  wire        core_fault,      // synced
    input  wire [2:0]  core_fault_cause,// held stable by core while core_fault=1
    input  wire [2:0]  pmu_state,
    input  wire        res_ready,

    output reg         sw_rst_req,      // pulse -> reset controller
    output reg         lockout,         // -> reset ctrl, PMU
    output reg         aon_lock,        // -> all AON register blocks
    output reg         safe_state,      // pin
    output reg  [3:0]  dbg              // pins
);
    wire wr = psel & penable & pwrite;
    wire bad_addr = (paddr[7:2] > 6'd7) | (paddr[1:0] != 2'b00);
    wire [2:0] a = paddr[4:2];
    wire w_ok = wr & ~bad_addr;

    // ---------------- POR-reset-only domain ----------------
    reg [4:0] rst_cause;
    reg [7:0] fail_cnt;
    reg       boot_valid;
    reg [3:0] lockout_limit;
    reg       held_d;                     // for CRIT detection

    wire fail_inc = fail_pulse | rst_cause_set[`RC_WDT];

    always @(posedge clk_aon or negedge rst_por_n) begin
        if (!rst_por_n) begin
            rst_cause     <= 5'b00001;      // POR
            fail_cnt      <= 8'd0;
            boot_valid    <= 1'b0;
            lockout_limit <= 4'd4;
            lockout       <= 1'b0;
            held_d        <= 1'b0;
        end else begin
            held_d <= crit_ok_held;
            // causes: set has priority over W1C
            rst_cause <= (rst_cause & ~((w_ok && a == 3'd0) ? pwdata[4:0] : 5'b0))
                       | rst_cause_set
                       | {3'b000, (held_d & ~crit_ok_held), 1'b0};
            if (fail_inc && fail_cnt != 8'hFF) fail_cnt <= fail_cnt + 1'b1;
            else if (w_ok && a == 3'd1 && pwdata[31]) fail_cnt <= 8'd0;
            if (fail_cnt >= {4'd0, lockout_limit} && lockout_limit != 0) lockout <= 1'b1;
            if (w_ok && a == 3'd2) boot_valid <= pwdata[0];
            if (w_ok && a == 3'd7 && !aon_lock) lockout_limit <= pwdata[3:0];
        end
    end

    // ---------------- rst_aon_n domain ----------------
    reg       dbg_sel;
    reg       cf_d;
    reg [2:0] cf_cause;
    reg [7:0] hb;
    always @(posedge clk_aon or negedge rst_aon_n) begin
        if (!rst_aon_n) begin
            aon_lock <= 1'b0; dbg_sel <= 1'b0; sw_rst_req <= 1'b0;
            cf_d <= 1'b0; cf_cause <= `FAULT_NONE; hb <= 8'd0;
        end else begin
            sw_rst_req <= w_ok && a == 3'd3 && pwdata == `PGV_SWRST_KEY;
            if (w_ok && a == 3'd4 && pwdata == `PGV_AON_LOCK_KEY) aon_lock <= 1'b1;
            if (w_ok && a == 3'd6 && !aon_lock) dbg_sel <= pwdata[0];
            cf_d <= core_fault;
            if (core_fault & ~cf_d) cf_cause <= core_fault_cause;   // load on rise
            hb <= hb + 1'b1;
        end
    end

    // ---------------- SAFE_STATE + debug pins (registered) ----------------
    always @(posedge clk_aon or negedge rst_por_n) begin
        if (!rst_por_n) begin
            safe_state <= 1'b1;
            dbg        <= 4'b0;
        end else begin
            safe_state <= lockout | ~crit_ok_held | sys_rst_active;
            dbg[1:0]   <= (pmu_state == `PMU_ACTIVE)                          ? 2'b00 :
                          (pmu_state == `PMU_IDLE)                            ? 2'b01 :
                          (pmu_state == `PMU_ENTERING || pmu_state == `PMU_SLEEP) ? 2'b10 : 2'b11;
            dbg[2]     <= res_ready;
            dbg[3]     <= dbg_sel ? hb[7] : core_fault;
        end
    end

    // ---------------- Read mux ----------------
    always @(*) begin
        prdata = 32'h0;
        if (psel && !pwrite && !bad_addr) case (a)
            3'd0: prdata = {27'h0, rst_cause};
            3'd1: prdata = {23'h0, lockout, fail_cnt};
            3'd2: prdata = {31'h0, boot_valid};
            3'd4: prdata = {31'h0, aon_lock};
            3'd5: prdata = {28'h0, cf_cause, core_fault};
            3'd6: prdata = {31'h0, dbg_sel};
            3'd7: prdata = {28'h0, lockout_limit};
            default: prdata = 32'h0;
        endcase
    end
    assign pready  = 1'b1;
    assign pslverr = psel & penable & bad_addr;
endmodule
