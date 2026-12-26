`timescale 1ns/1ps
// =============================================================================
// pgv_top.v -- PowerGuard-V chip top (v1.2)
// Owner: whole team (changes only after review).
// Pins: clk_main clk_aon rst_por_n vok_warn vok_crit ext_wake test_mode
//       uart_rx uart_tx safe_state dbg[3:0]
// =============================================================================
`include "pgv_defines.vh"
module pgv_top #(
    parameter N_HOLD      = 256,      // BOD reset-release hold (clk_aon cycles)
    parameter RST_STRETCH = 16,
    parameter ROM_HEX     = "boot.hex",
    parameter UART_DIV    = 868       // clk_main cycles per UART bit at reset (100 MHz / 115200)
)(
    input  wire       clk_main,
    input  wire       clk_aon,
    input  wire       rst_por_n,
    input  wire       vok_warn,
    input  wire       vok_crit,
    input  wire       ext_wake,
    input  wire       test_mode,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire       safe_state,
    output wire [3:0] dbg
);
    // ======================= Resets and clocks =======================
    wire rst_aon_n, rst_sys_n, sys_rst_active, res_ready;
    wire [4:0] rst_cause_set;
    wire crit_ok_held, wdt_rst_req, pmu_rst_req, sw_rst_req, lockout;
    wire cpu_en, mem_en, per_en;
    wire clk_cpu, clk_mem, clk_per;

    pgv_reset_ctrl #(.RST_STRETCH(RST_STRETCH)) u_rst (
        .clk_aon(clk_aon), .clk_main(clk_main), .rst_por_n(rst_por_n), .vok_crit(vok_crit),
        .test_mode(test_mode), .crit_ok_held(crit_ok_held), .wdt_rst_req(wdt_rst_req),
        .pmu_rst_req(pmu_rst_req), .sw_rst_req(sw_rst_req), .lockout(lockout),
        .rst_aon_n(rst_aon_n), .rst_sys_n(rst_sys_n), .sys_rst_active(sys_rst_active),
        .res_ready(res_ready), .rst_cause_set(rst_cause_set));

    pgv_clk_ctrl u_clk (
        .clk_main(clk_main), .rst_main_n(rst_sys_n), .test_mode(test_mode),
        .cpu_en(cpu_en), .mem_en(mem_en), .per_en(per_en),
        .clk_cpu(clk_cpu), .clk_mem(clk_mem), .clk_per(clk_per));

    // ======================= Clock-domain crossings (1-bit levels) =======================
    wire halt_req, halt_req_m;                          // aon -> main
    wire cpu_quiesced, uart_busy, core_fault;           // main side
    wire cpu_quiesced_a, uart_busy_a, core_fault_a, ext_wake_a;   // aon side
    wire [2:0] core_fault_cause;

    // Reset value 1: the core stays halted after reset until the PMU is ACTIVE.
    pgv_sync2 #(.RST_VAL(1'b1)) u_s_halt (.clk(clk_main), .rst_n(rst_sys_n), .d(halt_req),     .q(halt_req_m));
    pgv_sync2 u_s_quie (.clk(clk_aon),  .rst_n(rst_aon_n), .d(cpu_quiesced), .q(cpu_quiesced_a));
    pgv_sync2 u_s_ubsy (.clk(clk_aon),  .rst_n(rst_aon_n), .d(uart_busy),    .q(uart_busy_a));
    pgv_sync2 u_s_cflt (.clk(clk_aon),  .rst_n(rst_aon_n), .d(core_fault),   .q(core_fault_a));
    pgv_sync2 u_s_wake (.clk(clk_aon),  .rst_n(rst_aon_n), .d(ext_wake),     .q(ext_wake_a));

    // ======================= Switchable region =======================
    wire        ibus_req, ibus_rvalid, ibus_err;
    wire [31:0] ibus_addr, ibus_rdata;
    wire        dbus_req, dbus_we, dbus_ready, dbus_err;
    wire [3:0]  dbus_be;
    wire [31:0] dbus_addr, dbus_wdata, dbus_rdata;

    pgv_core u_core (
        .clk(clk_cpu), .rst_n(rst_sys_n),
        .ibus_req(ibus_req), .ibus_addr(ibus_addr), .ibus_rdata(ibus_rdata),
        .ibus_rvalid(ibus_rvalid), .ibus_err(ibus_err),
        .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_addr(dbus_addr),
        .dbus_wdata(dbus_wdata), .dbus_rdata(dbus_rdata), .dbus_ready(dbus_ready), .dbus_err(dbus_err),
        .halt_req(halt_req_m), .cpu_quiesced(cpu_quiesced),
        .core_fault(core_fault), .core_fault_cause(core_fault_cause));

    wire        rom_a_en, rom_b_en, imem_a_en, imem_b_en, imem_b_we, dmem_en, dmem_we;
    wire [31:0] rom_a_addr, rom_a_rdata, rom_b_addr, rom_b_rdata;
    wire [31:0] imem_a_addr, imem_a_rdata, imem_b_addr, imem_b_wdata, imem_b_rdata;
    wire [3:0]  dmem_be;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire        apb_req, apb_ready, apb_err, uart_req, uart_ready, uart_err;
    wire [31:0] apb_rdata, uart_rdata;

    pgv_bus u_bus (
        .clk(clk_mem), .rst_n(rst_sys_n),
        .ibus_req(ibus_req), .ibus_addr(ibus_addr), .ibus_rdata(ibus_rdata),
        .ibus_rvalid(ibus_rvalid), .ibus_err(ibus_err),
        .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_addr(dbus_addr),
        .dbus_wdata(dbus_wdata), .dbus_rdata(dbus_rdata), .dbus_ready(dbus_ready), .dbus_err(dbus_err),
        .rom_a_en(rom_a_en), .rom_a_addr(rom_a_addr), .rom_a_rdata(rom_a_rdata),
        .rom_b_en(rom_b_en), .rom_b_addr(rom_b_addr), .rom_b_rdata(rom_b_rdata),
        .imem_a_en(imem_a_en), .imem_a_addr(imem_a_addr), .imem_a_rdata(imem_a_rdata),
        .imem_b_en(imem_b_en), .imem_b_we(imem_b_we), .imem_b_addr(imem_b_addr),
        .imem_b_wdata(imem_b_wdata), .imem_b_rdata(imem_b_rdata),
        .dmem_en(dmem_en), .dmem_we(dmem_we), .dmem_be(dmem_be), .dmem_addr(dmem_addr),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .apb_req(apb_req), .apb_ready(apb_ready), .apb_rdata(apb_rdata), .apb_err(apb_err),
        .uart_req(uart_req), .uart_ready(uart_ready), .uart_rdata(uart_rdata), .uart_err(uart_err));

    pgv_boot_rom #(.HEX(ROM_HEX)) u_rom (
        .clk(clk_mem),
        .a_en(rom_a_en), .a_addr(rom_a_addr), .a_rdata(rom_a_rdata),
        .b_en(rom_b_en), .b_addr(rom_b_addr), .b_rdata(rom_b_rdata));

    pgv_imem u_imem (
        .clk(clk_mem),
        .a_en(imem_a_en), .a_addr(imem_a_addr), .a_rdata(imem_a_rdata),
        .b_en(imem_b_en), .b_we(imem_b_we), .b_addr(imem_b_addr),
        .b_wdata(imem_b_wdata), .b_rdata(imem_b_rdata));

    pgv_dmem u_dmem (
        .clk(clk_mem), .en(dmem_en), .we(dmem_we), .be(dmem_be),
        .addr(dmem_addr), .wdata(dmem_wdata), .rdata(dmem_rdata));

    pgv_uart #(.BAUD_DIV(UART_DIV)) u_uart (
        .clk_per(clk_per), .rst_sys_n(rst_sys_n),
        .req(uart_req), .we(dbus_we), .be(dbus_be), .addr(dbus_addr[7:0]), .wdata(dbus_wdata),
        .ready(uart_ready), .rdata(uart_rdata), .err(uart_err),
        .uart_rx(uart_rx), .uart_tx(uart_tx), .uart_busy(uart_busy));

    // ======================= APB bridge =======================
    wire        psel, penable, pwrite, pready, pslverr;
    wire [11:0] paddr;
    wire [31:0] pwdata, prdata;
    wire [2:0]  apb_err_flags;

    pgv_apb_bridge u_bridge (
        .clk_per(clk_per), .rst_sys_n(rst_sys_n),
        .req(apb_req), .we(dbus_we), .be(dbus_be), .addr(dbus_addr), .wdata(dbus_wdata),
        .ready(apb_ready), .rdata(apb_rdata), .err(apb_err), .err_flags(apb_err_flags),
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr));

    // ======================= Always-on region =======================
    wire sel_pmu, sel_wdt, sel_bod, sel_wt, sel_sys;
    wire [31:0] rd_pmu, rd_wdt, rd_bod, rd_wt, rd_sys;
    wire rdy_pmu, rdy_wdt, rdy_bod, rdy_wt, rdy_sys;
    wire err_pmu, err_wdt, err_bod, err_wt, err_sys;

    pgv_apb_decode u_dec (
        .psel(psel), .paddr(paddr), .prdy(pready), .prd(prdata), .perr(pslverr),
        .sel_pmu(sel_pmu), .sel_wdt(sel_wdt), .sel_bod(sel_bod), .sel_wt(sel_wt), .sel_sys(sel_sys),
        .rd_pmu(rd_pmu), .rd_wdt(rd_wdt), .rd_bod(rd_bod), .rd_wt(rd_wt), .rd_sys(rd_sys),
        .rdy_pmu(rdy_pmu), .rdy_wdt(rdy_wdt), .rdy_bod(rdy_bod), .rdy_wt(rdy_wt), .rdy_sys(rdy_sys),
        .err_pmu(err_pmu), .err_wdt(err_wdt), .err_bod(err_bod), .err_wt(err_wt), .err_sys(err_sys));

    wire sleep_req, sleep_ack, wake_start, wdt_wake_req, wake_evt, wt_restart, tick;
    wire warn_sync, bod_ready, crit_seen, fail_pulse, aon_lock;
    wire [1:0] sleep_class, wdt_stage;
    wire [2:0] pmu_state;

    pgv_pmu #(.T_WAKE_MIN(RST_STRETCH + 8)) u_pmu (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n), .aon_lock(aon_lock), .sys_rst_active(sys_rst_active),
        .psel(sel_pmu), .penable(penable), .pwrite(pwrite), .paddr(paddr[7:0]), .pwdata(pwdata),
        .prdata(rd_pmu), .pready(rdy_pmu), .pslverr(err_pmu),
        .halt_req(halt_req), .cpu_quiesced(cpu_quiesced_a), .uart_busy(uart_busy_a),
        .sleep_req(sleep_req), .sleep_class(sleep_class), .sleep_ack(sleep_ack),
        .wake_start(wake_start), .wdt_wake_req(wdt_wake_req),
        .wake_evt(wake_evt), .ext_wake(ext_wake_a), .wt_restart(wt_restart),
        .warn_sync(warn_sync), .bod_ready(bod_ready),
        .res_ready(res_ready), .lockout(lockout), .pmu_rst_req(pmu_rst_req), .fail_pulse(fail_pulse),
        .cpu_en(cpu_en), .mem_en(mem_en), .per_en(per_en), .pmu_state(pmu_state));

    pgv_wdt u_wdt (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .psel(sel_wdt), .penable(penable), .pwrite(pwrite), .paddr(paddr[7:0]), .pwdata(pwdata),
        .prdata(rd_wdt), .pready(rdy_wdt), .pslverr(err_wdt),
        .tick(tick), .sleep_req(sleep_req), .sleep_class(sleep_class), .sleep_ack(sleep_ack),
        .wake_start(wake_start), .core_fault(core_fault_a),
        .wdt_wake_req(wdt_wake_req), .wdt_rst_req(wdt_rst_req), .wdt_stage(wdt_stage));

    pgv_wake_timer u_wt (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .psel(sel_wt), .penable(penable), .pwrite(pwrite), .paddr(paddr[7:0]), .pwdata(pwdata),
        .prdata(rd_wt), .pready(rdy_wt), .pslverr(err_wt),
        .wt_restart(wt_restart), .wake_evt(wake_evt), .tick(tick));

    pgv_bod_apb #(.N_HOLD(N_HOLD)) u_bod (
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n), .rst_por_n(rst_por_n), .test_mode(test_mode),
        .psel(sel_bod), .penable(penable), .pwrite(pwrite), .paddr(paddr[7:0]), .pwdata(pwdata),
        .prdata(rd_bod), .pready(rdy_bod), .pslverr(err_bod),
        .aon_lock(aon_lock), .vok_warn(vok_warn), .vok_crit(vok_crit),
        .warn_sync(warn_sync), .bod_ready(bod_ready), .crit_ok_held(crit_ok_held), .crit_seen(crit_seen));

    pgv_sys u_sys (
        .clk_aon(clk_aon), .rst_por_n(rst_por_n), .rst_aon_n(rst_aon_n),
        .psel(sel_sys), .penable(penable), .pwrite(pwrite), .paddr(paddr[7:0]), .pwdata(pwdata),
        .prdata(rd_sys), .pready(rdy_sys), .pslverr(err_sys),
        .rst_cause_set(rst_cause_set), .crit_ok_held(crit_ok_held), .fail_pulse(fail_pulse),
        .sys_rst_active(sys_rst_active), .core_fault(core_fault_a), .core_fault_cause(core_fault_cause),
        .pmu_state(pmu_state), .res_ready(res_ready), .apb_err_flags(apb_err_flags),
        .sw_rst_req(sw_rst_req), .lockout(lockout), .aon_lock(aon_lock),
        .safe_state(safe_state), .dbg(dbg));
endmodule
