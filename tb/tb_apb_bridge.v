// =============================================================================
// tb_apb_bridge.v -- self-checking testbench for pgv_apb_bridge.v
// Parameters: PER_NS / AON_NS = clock periods (run script tries 4 ratios).
// An APB slave model (64 registers, random wait states, PSLVERR above 0x100)
// sits on the AON side.
// Run from sim/:   sh run_apb_bridge.sh   (or run_apb_bridge.bat)
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_apb_bridge;
    parameter integer PER_NS = 10;
    parameter integer AON_NS = 70;
    localparam integer RATIO = (AON_NS + PER_NS - 1) / PER_NS;
    localparam [19:0]  TMO   = 40 * RATIO + 40;      // > one transfer, small enough to test

    reg clk_per = 0, clk_aon = 0, aon_run = 1;
    always #(PER_NS/2.0) clk_per = ~clk_per;
    always #(AON_NS/2.0) if (aon_run) clk_aon = ~clk_aon;
    reg rst_sys_n = 0, rst_aon_n = 0;

    // core side
    reg         req = 0, we = 0;
    reg  [3:0]  be = 4'hF;
    reg  [31:0] addr = 0, wdata = 0;
    wire        ready, err;
    wire [31:0] rdata;
    wire [2:0]  err_flags;
    // AON side
    wire        psel, penable, pwrite;
    wire [11:0] paddr;
    wire [31:0] pwdata;
    wire [31:0] prdata;
    reg         pready, pslverr;

    pgv_apb_bridge #(.TIMEOUT(TMO)) dut (
        .clk_per(clk_per), .rst_sys_n(rst_sys_n),
        .req(req), .we(we), .be(be), .addr(addr), .wdata(wdata),
        .ready(ready), .rdata(rdata), .err(err), .err_flags(err_flags),
        .clk_aon(clk_aon), .rst_aon_n(rst_aon_n),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
        .prdata(prdata), .pready(pready), .pslverr(pslverr));

    // ---------------- APB slave model ----------------
    reg [31:0] regs [0:63];
    integer wait_cnt = 0, apb_writes = 0, proto_err = 0;
    reg [11:0] a_q; reg [31:0] d_q; reg w_q;
    assign prdata = (psel && !pwrite && paddr < 12'h100) ? regs[paddr[7:2]] : 32'h0;
    always @(*) begin
        pready  = psel & penable & (wait_cnt == 0);
        pslverr = pready & (paddr >= 12'h100);
    end
    always @(posedge clk_aon) begin
        // APB rule: address / data / write stable from SETUP to the end
        if (psel && penable && (paddr !== a_q || pwdata !== d_q || pwrite !== w_q)) proto_err = proto_err + 1;
        if (psel && !penable) begin a_q <= paddr; d_q <= pwdata; w_q <= pwrite; wait_cnt <= $random & 3; end
        else if (psel && penable && wait_cnt > 0) wait_cnt <= wait_cnt - 1;
        if (pready && pwrite && paddr < 12'h100) begin regs[paddr[7:2]] <= pwdata; apb_writes = apb_writes + 1; end
    end

    integer pass = 0, fail = 0;
    task check(input cond, input [8*52-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  [per %0d ns : aon %0d ns] %0s", PER_NS, AON_NS, name); end
            else      begin fail = fail + 1; $display("FAIL  [per %0d ns : aon %0d ns] %0s  (t=%0t)", PER_NS, AON_NS, name, $time); end
        end
    endtask

    // ---------------- DBUS master ----------------
    reg last_err; reg [31:0] last_rd; integer lat;
    task bus(input w, input [31:0] a, input [31:0] d, input [3:0] b);
        begin
            @(posedge clk_per); #1 req = 1; we = w; addr = a; wdata = d; be = b; lat = 0;
            @(posedge clk_per); while (!ready) begin @(posedge clk_per); lat = lat + 1; end
            last_err = err; last_rd = rdata;
            #1 req = 0; we = 0; be = 4'hF;
        end
    endtask
    task wr(input [31:0] a, input [31:0] d); bus(1, a, d, 4'hF); endtask
    task rd(input [31:0] a);                 bus(0, a, 0, 4'hF); endtask

    integer i, bad, w0;
    reg [31:0] exp [0:63];

    initial begin
        for (i = 0; i < 64; i = i + 1) regs[i] = 32'h0;
        #(3*AON_NS) rst_aon_n = 1; #(3*AON_NS) rst_sys_n = 1; #(5*AON_NS);

        // T1 write + read back
        wr(32'h4000_0010, 32'hDEAD_BEEF);
        check(!last_err && regs[4] == 32'hDEAD_BEEF,              "T1 write reaches the APB register");
        rd(32'h4000_0010);
        check(!last_err && last_rd == 32'hDEAD_BEEF,              "T1 read returns the value");

        // T2 many back-to-back accesses with random data
        bad = 0;
        for (i = 0; i < 64; i = i + 1) begin exp[i] = $random; wr(32'h4000_0000 + 4*i, exp[i]); end
        for (i = 0; i < 64; i = i + 1) begin rd(32'h4000_0000 + 4*i); if (last_rd !== exp[i] || last_err) bad = bad + 1; end
        check(bad == 0,                                            "T2 64 writes + 64 reads, all correct");
        check(proto_err == 0,                                      "T2 APB signals stable during every transfer");

        // T3 sub-word / misaligned: error, never forwarded
        w0 = apb_writes;
        bus(1, 32'h4000_0020, 32'h1, 4'h1);
        check(last_err && err_flags[0],                            "T3 byte write -> err + SUBWORD flag");
        bus(0, 32'h4000_0022, 0, 4'hF);
        check(last_err,                                            "T3 misaligned read -> err");
        check(apb_writes == w0,                                    "T3 nothing sent to the APB");

        // T4 bad AON address -> PSLVERR -> err
        wr(32'h4000_0400, 32'h1);
        check(last_err && err_flags[1],                            "T4 PSLVERR -> err + BAD_ADDR flag");
        rd(32'h4000_0010);
        check(!last_err && last_rd == exp[4],                      "T4 next access works normally");

        // T5 timeout: stop clk_aon
        aon_run = 0;
        wr(32'h4000_0030, 32'h1234_5678);
        check(last_err && err_flags[2],                            "T5 clk_aon stopped -> err + TIMEOUT flag");
        rd(32'h4000_0010);
        check(last_err,                                            "T5 next access also times out (AON still busy)");
        aon_run = 1;
        #(20*AON_NS);
        rd(32'h4000_0010);
        check(!last_err && last_rd == exp[4],                      "T5 after clk_aon returns: works again");
        check(regs[12] == 32'h1234_5678,                           "T5 late write finished once, not lost or torn");

        // T6 system reset in the middle of a write
        @(posedge clk_per); #1 req = 1; we = 1; addr = 32'h4000_0040; wdata = 32'hCAFE_F00D; be = 4'hF;
        wait (psel); #1 rst_sys_n = 0;            // core-side reset while APB is busy
        req = 0; we = 0;
        #(10*AON_NS) rst_sys_n = 1; #(10*AON_NS);
        check(regs[16] == 32'hCAFE_F00D,                           "T6 sys reset mid-write: AON write completes intact");
        rd(32'h4000_0010);
        check(!last_err && last_rd == exp[4],                      "T6 bridge works after the sys reset");
        check(err_flags == 3'b000,                                 "T6 sticky flags cleared by rst_sys_n");
        check(proto_err == 0,                                      "T6 APB protocol never violated");

        $display("--------------------------------------------");
        $display("tb_apb_bridge [clk_per %0d ns, clk_aon %0d ns]: %0d passed, %0d failed", PER_NS, AON_NS, pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #(5000.0 * 200 * AON_NS); $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
