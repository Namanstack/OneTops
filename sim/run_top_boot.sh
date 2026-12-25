#!/bin/sh
# Whole-chip boot test (boot ROM + UART loader + program in IMEM).
# Run from the sim/ folder:   sh run_top_boot.sh
set -e
iverilog -g2005 -Wall -o tb_top_boot.vvp -f files.f ../tb/tb_top_boot.v
vvp -n tb_top_boot.vvp
