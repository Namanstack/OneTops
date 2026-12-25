// =============================================================================
// tb_core.v -- self-checking testbench for pgv_core
// Uses the REAL pgv_bus + Boot ROM / IMEM / DMEM models from the repo.
// Programs are written straight into the Boot ROM array (encodings checked
// against the RISC-V spec; comments show the assembly).
// Run from sim/:   sh run_core.sh   (or run_core.bat)   -> RESULT: PASS
// =============================================================================
`timescale 1ns/1ps
`include "pgv_defines.vh"
module tb_core;
    reg clk_mem = 0; always #5 clk_mem = ~clk_mem;
    reg gate = 1;    wire clk_cpu = clk_mem & gate;          // PMU-style clock gate
    reg rst_n = 0, halt_req = 0;

    wire        ibus_req, ibus_rvalid, ibus_err;
    wire [31:0] ibus_addr, ibus_rdata;
    wire        dbus_req, dbus_we, dbus_ready, dbus_err;
    wire [3:0]  dbus_be;
    wire [31:0] dbus_addr, dbus_wdata, dbus_rdata;
    wire        cpu_quiesced, core_fault;
    wire [2:0]  core_fault_cause;

    pgv_core #(.RF_RESET(1)) dut (
        .clk(clk_cpu), .rst_n(rst_n),
        .ibus_req(ibus_req), .ibus_addr(ibus_addr), .ibus_rdata(ibus_rdata),
        .ibus_rvalid(ibus_rvalid), .ibus_err(ibus_err),
        .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_addr(dbus_addr),
        .dbus_wdata(dbus_wdata), .dbus_rdata(dbus_rdata), .dbus_ready(dbus_ready), .dbus_err(dbus_err),
        .halt_req(halt_req), .cpu_quiesced(cpu_quiesced),
        .core_fault(core_fault), .core_fault_cause(core_fault_cause));

    wire        rom_a_en, rom_b_en, imem_a_en, imem_b_en, imem_b_we, dmem_en, dmem_we;
    wire [31:0] rom_a_addr, rom_a_rdata, rom_b_addr, rom_b_rdata;
    wire [31:0] imem_a_addr, imem_a_rdata, imem_b_addr, imem_b_wdata, imem_b_rdata;
    wire [3:0]  dmem_be;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire        apb_req, uart_req;

    pgv_bus u_bus (
        .clk(clk_mem), .rst_n(rst_n),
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
        .apb_req(apb_req), .apb_ready(1'b1), .apb_rdata(32'h0), .apb_err(1'b0),
        .uart_req(uart_req), .uart_ready(1'b1), .uart_rdata(32'h0), .uart_err(1'b0));

    pgv_boot_rom #(.HEX("no_file.hex")) u_rom (.clk(clk_mem),
        .a_en(rom_a_en), .a_addr(rom_a_addr), .a_rdata(rom_a_rdata),
        .b_en(rom_b_en), .b_addr(rom_b_addr), .b_rdata(rom_b_rdata));
    pgv_imem u_imem (.clk(clk_mem),
        .a_en(imem_a_en), .a_addr(imem_a_addr), .a_rdata(imem_a_rdata),
        .b_en(imem_b_en), .b_we(imem_b_we), .b_addr(imem_b_addr),
        .b_wdata(imem_b_wdata), .b_rdata(imem_b_rdata));
    pgv_dmem u_dmem (.clk(clk_mem), .en(dmem_en), .we(dmem_we), .be(dmem_be),
        .addr(dmem_addr), .wdata(dmem_wdata), .rdata(dmem_rdata));

    // ---------------- helpers ----------------
    reg  [31:0] rom   [0:127];
    reg  [31:0] exp_d [0:31];
    integer n_main, n_exp, i, pass = 0, fail = 0, k, cnt0;
    integer bus_after_fault;

    task check(input cond, input [8*56-1:0] name);
        begin
            if (cond) begin pass = pass + 1; $display("PASS  %0s", name); end
            else      begin fail = fail + 1; $display("FAIL  %0s  (t=%0t)", name, $time); end
        end
    endtask
    task clear_rom; begin for (i = 0; i < 128; i = i + 1) rom[i] = 32'h0000_0013; end endtask
    task load_and_reset;
        begin
            for (i = 0; i < 128; i = i + 1) u_rom.mem[i] = rom[i];
            for (i = 0; i < 1024; i = i + 1) u_dmem.mem[i] = 32'h0;
            rst_n = 0; repeat (3) @(posedge clk_mem); #1 rst_n = 1;
        end
    endtask
    // count bus requests after the fault (must be none)
    always @(posedge clk_mem) if (core_fault && (dbus_req || ibus_req)) bus_after_fault = bus_after_fault + 1;

    task run_fault(input [2:0] exp, input [8*56-1:0] name);
        begin
            load_and_reset; bus_after_fault = 0;
            repeat (60) @(posedge clk_mem); #1;
            check(core_fault === 1'b1 && core_fault_cause === exp &&
                  dut.u_regfile.regs[1] === 32'd0 && bus_after_fault == 0, name);
            if (core_fault_cause !== exp) $display("      cause = %0d, expected %0d", core_fault_cause, exp);
        end
    endtask

    initial begin
        $dumpfile("tb_core.vcd"); $dumpvars(0, tb_core);

        // ===================== T1: main program =====================
        clear_rom;
        // ---- main program ----
        rom[0] = 32'h20000fb7;  // lui x31,0x20000   (DMEM base)
        rom[1] = 32'h06400093;  // addi x1,x0,100
        rom[2] = 32'hff900113;  // addi x2,x0,-7
        rom[3] = 32'h002081b3;  // add x3,x1,x2 -> 93
        rom[4] = 32'h003fa023;  // sw x3,0(x31)
        rom[5] = 32'h000fa203;  // lw x4,0(x31)
        rom[6] = 32'h00120293;  // addi x5,x4,1 -> 94 (load-use)
        rom[7] = 32'h005fa223;  // sw x5,4(x31)
        rom[8] = 32'hf8000313;  // addi x6,x0,-128
        rom[9] = 32'h006f8423;  // sb x6,8(x31)
        rom[10] = 32'h006f9523;  // sh x6,10(x31)
        rom[11] = 32'h008f8383;  // lb x7,8(x31) -> -128
        rom[12] = 32'h008fc403;  // lbu x8,8(x31) -> 128
        rom[13] = 32'h00af9483;  // lh x9,10(x31) -> -128
        rom[14] = 32'h00afd503;  // lhu x10,10(x31) -> 0xFF80
        rom[15] = 32'h007fa623;  // sw x7,12
        rom[16] = 32'h008fa823;  // sw x8,16
        rom[17] = 32'h009faa23;  // sw x9,20
        rom[18] = 32'h00afac23;  // sw x10,24
        rom[19] = 32'h00114463;  // blt x2,x1,+8 (taken)
        rom[20] = 32'h00100593;  // addi x11,x0,1 (skipped)
        rom[21] = 32'h00117463;  // bgeu x2,x1,+8 (taken)
        rom[22] = 32'h00258593;  // addi x11,x11,2 (skipped)
        rom[23] = 32'h0080066f;  // jal x12,+8
        rom[24] = 32'h00458593;  // addi x11,x11,4 (skipped)
        rom[25] = 32'h00000697;  // auipc x13,0
        rom[26] = 32'h00c68767;  // jalr x14,12(x13)
        rom[27] = 32'h00858593;  // addi x11,x11,8 (skipped)
        rom[28] = 32'h00bfae23;  // sw x11,28 -> 0
        rom[29] = 32'hb02027f3;  // csrr x15,minstret
        rom[30] = 32'hb0202873;  // csrr x16,minstret
        rom[31] = 32'h40f808b3;  // sub x17,x16,x15 -> 1
        rom[32] = 32'h031fa023;  // sw x17,32
        rom[33] = 32'h30102973;  // csrr x18,misa
        rom[34] = 32'h032fa223;  // sw x18,36
        rom[35] = 32'hf14029f3;  // csrr x19,mhartid
        rom[36] = 32'h033fa423;  // sw x19,40
        rom[37] = 32'hb0002a73;  // csrr x20,mcycle
        rom[38] = 32'hb0002af3;  // csrr x21,mcycle
        rom[39] = 32'h414a8b33;  // sub x22,x21,x20 -> 1
        rom[40] = 32'h036fa623;  // sw x22,44
        rom[41] = 32'h12345bb7;  // lui x23,0x12345
        rom[42] = 32'h678b8b93;  // addi x23,x23,0x678
        rom[43] = 32'h037fa823;  // sw x23,48
        rom[44] = 32'h0ff0000f;  // fence (NOP)
        rom[45] = 32'h021faa23;  // sw x1,52 -> 100
        rom[46] = 32'h02efac23;  // sw x14,56 -> return addr of jalr
        rom[47] = 32'h02cfae23;  // sw x12,60 -> return addr of jal
        rom[48] = 32'h00100073;  // ebreak (end -> FAULT_ILLEGAL)
        n_main = 49;
        exp_d[0] = 32'h0000005d;
        exp_d[1] = 32'h0000005e;
        exp_d[2] = 32'hff800080;
        exp_d[3] = 32'hffffff80;
        exp_d[4] = 32'h00000080;
        exp_d[5] = 32'hffffff80;
        exp_d[6] = 32'h0000ff80;
        exp_d[7] = 32'h00000000;
        exp_d[8] = 32'h00000001;
        exp_d[9] = 32'h40000100;
        exp_d[10] = 32'h00000000;
        exp_d[11] = 32'h00000001;
        exp_d[12] = 32'h12345678;
        exp_d[13] = 32'h00000064;
        exp_d[14] = 32'h0000006c;
        exp_d[15] = 32'h00000060;
        n_exp = 16;
        load_and_reset;
        k = 0; while (!core_fault && k < 2000) begin @(posedge clk_mem); k = k + 1; end
        #1;
        for (i = 0; i < n_exp; i = i + 1)
            if (u_dmem.mem[i] !== exp_d[i]) $display("      DMEM[%0d] = %h, expected %h", i*4, u_dmem.mem[i], exp_d[i]);
        check(u_dmem.mem[0] == 93 && u_dmem.mem[1] == 94,         "T1 ADD/ADDI, SW/LW, load-use forwarding");
        check(u_dmem.mem[2] == exp_d[2],                          "T1 SB + SH byte lanes in DMEM");
        check(u_dmem.mem[3] == exp_d[3] && u_dmem.mem[4] == exp_d[4] &&
              u_dmem.mem[5] == exp_d[5] && u_dmem.mem[6] == exp_d[6], "T1 LB / LBU / LH / LHU sign + zero extend");
        check(u_dmem.mem[7] == 0,                                 "T1 BLT, BGEU, JAL, JALR skip correctly");
        check(u_dmem.mem[14] == exp_d[14] && u_dmem.mem[15] == exp_d[15], "T1 JAL / JALR link = PC+4");
        check(u_dmem.mem[8] == 1,                                 "T1 minstret counts 1 per instruction");
        check(u_dmem.mem[9] == 32'h4000_0100,                     "T1 misa = RV32I");
        check(u_dmem.mem[10] == 0,                                "T1 mhartid = 0");
        check(u_dmem.mem[11] == 1,                                "T1 mcycle counts every cycle");
        check(u_dmem.mem[12] == 32'h1234_5678,                    "T1 LUI + ADDI");
        check(u_dmem.mem[13] == 100,                              "T1 FENCE acts as NOP");
        check(core_fault && core_fault_cause == `FAULT_ILLEGAL,   "T1 EBREAK -> FAULT_HALT, cause ILLEGAL");
        check(dut.u_csr.mfaultpc == (n_main - 1) * 4,            "T1 mfaultpc = PC of EBREAK");

        // ===================== T2: faults =====================
        // illegal 0xFFFFFFFF
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'hffffffff;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F1 illegal 0xFFFFFFFF");
        // ECALL
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h00000073;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F2 ECALL");
        // EBREAK
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h00100073;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F3 EBREAK");
        // CSR write (csrw mcycle)
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'hb0001073;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F4 CSR write (csrw mcycle)");
        // unknown CSR 0x340
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h340022f3;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F5 unknown CSR 0x340");
        // MRET
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h30200073;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd1, "F6 MRET");
        // misaligned jump (jalr to 0x2)
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h00200113;
        rom[2] = 32'h00010067;
        rom[3] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd2, "F7 misaligned jump (jalr to 0x2)");
        // misaligned LW
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h002fa283;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd3, "F8 misaligned LW");
        // misaligned SH
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h005f90a3;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd3, "F9 misaligned SH");
        // load from unmapped 0x3000_0000
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h30000137;
        rom[2] = 32'h00012283;
        rom[3] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd4, "F10 load from unmapped 0x3000_0000");
        // store to ROM
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h04502023;
        rom[2] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd4, "F11 store to ROM");
        // jump to unmapped 0x0000_0400 (fetch error)
        clear_rom; rom[0] = 32'h20000fb7;
        rom[1] = 32'h40000113;
        rom[2] = 32'h00010067;
        rom[3] = 32'h00100093;   // addi x1,x0,1  must NOT run
        run_fault(3'd4, "F12 jump to unmapped 0x0000_0400 (fetch error)");

        // ===================== T3: halt / quiesce / clock gate =====================
        clear_rom;
        rom[0] = 32'h20000fb7;
        rom[1] = 32'h00128293;
        rom[2] = 32'h005fa023;
        rom[3] = 32'hff9ff06f;
        load_and_reset;
        repeat (40) @(posedge clk_mem); @(negedge clk_mem);
        halt_req = 1;
        k = 0; while (!cpu_quiesced && k < 50) begin @(posedge clk_mem); k = k + 1; end
        #1;
        check(cpu_quiesced === 1'b1,                            "T3 halt_req -> cpu_quiesced");
        check(!ibus_req && !dbus_req,                           "T3 no bus activity when quiesced");
        cnt0 = u_dmem.mem[0];
        @(negedge clk_mem); gate = 0;                           // PMU gates clk_cpu
        repeat (20) @(posedge clk_mem); #1;
        check(u_dmem.mem[0] == cnt0,                            "T3 nothing runs while clock is gated");
        @(negedge clk_mem); gate = 1;
        @(negedge clk_mem); halt_req = 0;
        repeat (40) @(posedge clk_mem); #1;
        check(u_dmem.mem[0] > cnt0 && !core_fault,              "T3 resumes correctly after wake");
        // halt while faulted still gives quiesced
        clear_rom; rom[0] = 32'hFFFFFFFF; load_and_reset;
        repeat (10) @(posedge clk_mem); @(negedge clk_mem); halt_req = 1;
        repeat (5) @(posedge clk_mem); #1;
        check(core_fault && cpu_quiesced,                       "T3 faulted core still answers halt_req");
        halt_req = 0;

        // ===================== T4: reset clears the fault =====================
        clear_rom;
        rom[0] = 32'h20000fb7;
        rom[1] = 32'h00128293;
        rom[2] = 32'h005fa023;
        rom[3] = 32'hff9ff06f;
        load_and_reset;
        repeat (40) @(posedge clk_mem); #1;
        check(!core_fault && core_fault_cause == `FAULT_NONE && u_dmem.mem[0] > 0,
                                                                "T4 reset clears core_fault, program runs");

        $display("--------------------------------------------");
        $display("tb_core: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #2_000_000; $display("TIMEOUT"); $display("RESULT: FAIL"); $finish; end
endmodule
