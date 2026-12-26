#!/bin/sh
# Whole-chip sleep / wake test. Run from the sim/ folder:   sh run_top_sleep.sh
set -e
iverilog -g2012 -Wall -o tb_top_sleep.vvp -f files.f ../tb/tb_top_sleep.v
vvp -n tb_top_sleep.vvp
