`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_rand;
    parameter WAIT = 0; parameter HALT = 0;
    reg clk_raw = 0; always #5 clk_raw = ~clk_raw;
    reg gate = 1; wire clk = clk_raw & gate;
    reg rst_n = 0; reg halt = 0;
    wire ibus_req, dbus_req, dbus_we, q, fault; wire [31:0] ibus_addr, dbus_addr, dbus_wdata; wire [3:0] dbus_be; wire [2:0] cause;
    reg [31:0] ibus_rdata; reg ibus_rvalid = 0, ibus_err = 0;
    reg [31:0] dbus_rdata; reg dbus_ready, dbus_err;
    reg [31:0] imem [0:1023]; reg [31:0] dmem [0:1023];
    pgv_core #(.RF_RESET(1)) dut (.clk(clk), .rst_n(rst_n),
        .ibus_req(ibus_req), .ibus_addr(ibus_addr), .ibus_rdata(ibus_rdata), .ibus_rvalid(ibus_rvalid), .ibus_err(ibus_err),
        .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_addr(dbus_addr), .dbus_wdata(dbus_wdata),
        .dbus_rdata(dbus_rdata), .dbus_ready(dbus_ready), .dbus_err(dbus_err),
        .halt_req(halt), .cpu_quiesced(q), .core_fault(fault), .core_fault_cause(cause));
    // IBUS: fixed latency 1; output garbage when no request (skid must cover)
    always @(posedge clk) begin
        ibus_rvalid <= ibus_req;
        ibus_rdata  <= ibus_req ? imem[ibus_addr[11:2]] : 32'hDEADBEEF;
        ibus_err    <= ibus_req && (ibus_addr >= 32'h1000);
    end
    // DBUS: ready after 1..4 cycles (WAIT) or always next cycle; checks the master holds stable
    integer cnt = 0; reg [72:0] hold; integer perr = 0;
    always @(*) begin
        dbus_ready = dbus_req && (cnt == 0);
        dbus_rdata = dmem[dbus_addr[11:2]];
        dbus_err   = 1'b0;
    end
    reg was_req = 0;
    always @(posedge clk) begin
        if (dbus_req && was_req && !dbus_ready_q && hold !== {dbus_we, dbus_be, dbus_addr, dbus_wdata}) perr = perr + 1;
        hold <= {dbus_we, dbus_be, dbus_addr, dbus_wdata};
        was_req <= dbus_req;
        if (dbus_req && dbus_ready) begin
            if (dbus_we) begin
                if (dbus_be[0]) dmem[dbus_addr[11:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) dmem[dbus_addr[11:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) dmem[dbus_addr[11:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) dmem[dbus_addr[11:2]][31:24] <= dbus_wdata[31:24];
            end
            cnt <= WAIT ? ($random & 3) + 1 : 1;
        end else if (dbus_req && cnt > 0) cnt <= cnt - 1;
        else if (!dbus_req) cnt <= WAIT ? ($random & 3) : 1;
    end
    reg dbus_ready_q = 0; always @(posedge clk) dbus_ready_q <= dbus_ready;
    // random PMU halts with clock gating
    integer hq = 0;
    always @(negedge clk_raw) if (HALT && rst_n && !fault) begin
        if (!halt && (($random & 15) == 0)) halt <= 1;
        else if (halt && q && gate && (($random & 1)==0)) begin
            if (dbus_req || ibus_req) begin $display("ERROR bus active while quiesced"); hq = hq + 1; end
            gate <= 0;
        end else if (!gate && (($random & 3)==0)) gate <= 1;
        else if (halt && gate && q && (($random & 3)==0)) halt <= 0;
    end
    integer i, f, errs, cyc; reg [31:0] e;
    initial begin
        $readmemh("imem.hex", imem);
        for (i=0;i<1024;i=i+1) dmem[i]=0;
        #22 rst_n = 1; cyc = 0;
        while (!fault && cyc < 200000) begin @(posedge clk_raw); cyc = cyc + 1; end
        errs = hq + perr;
        if (perr) $display("ERROR dbus not held stable %0d times", perr);
        f = $fopen("exp.txt","r");
        for (i=1;i<32;i=i+1) begin
            if ($fscanf(f,"%h\n",e)) ;
            if (dut.u_regfile.regs[i] !== e) begin if (errs<10) $display("REG x%0d = %h exp %h", i, dut.u_regfile.regs[i], e); errs=errs+1; end
        end
        for (i=0;i<1024;i=i+1) begin
            if ($fscanf(f,"%h\n",e)) ;
            if (dmem[i] !== e) begin if (errs<10) $display("MEM[%h] = %h exp %h", i*4, dmem[i], e); errs=errs+1; end
        end
        if (cause !== `FAULT_ILLEGAL) begin $display("end cause %0d (exp ILLEGAL from EBREAK)", cause); errs=errs+1; end
        $display("RESULT %s errs=%0d cycles=%0d", errs ? "FAIL":"PASS", errs, cyc);
        $finish;
    end
endmodule
