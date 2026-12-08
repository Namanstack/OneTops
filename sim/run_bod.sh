#!/bin/sh
# BOD block test. Run from the sim/ folder:   sh run_bod.sh
set -e
iverilog -g2005 -Wall -o tb_bod.vvp ../rtl/aon/bod_digital.v ../tb/tb_bod.v
vvp -n tb_bod.vvp
# Waveform: gtkwave tb_bod.vcd
