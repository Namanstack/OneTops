#!/bin/sh
# Whole-chip smoke test. Run from the sim/ folder:   sh run_smoke.sh
set -e
iverilog -g2005 -Wall -o tb_top_smoke.vvp -f files.f ../tb/tb_top_smoke.v
vvp -n tb_top_smoke.vvp
# Waveform: gtkwave tb_top_smoke.vcd
