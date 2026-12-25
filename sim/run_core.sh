#!/bin/sh
# RV32I core test (core + real bus + memories). Run from the sim/ folder:   sh run_core.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -I ../rtl/core -o tb_core.vvp \
  ../rtl/core/rv32i_regfile.v ../rtl/core/rv32i_decoder.v ../rtl/core/rv32i_alu.v \
  ../rtl/core/rv32i_lsu.v ../rtl/core/rv32i_csr.v ../rtl/core/pgv_core.v \
  ../rtl/bus/pgv_bus.v ../rtl/mem/pgv_mems.v ../tb/tb_core.v
vvp -n tb_core.vvp
# Waveform: gtkwave tb_core.vcd
