#!/bin/sh
# reset_ctrl test. Run from the sim/ folder:   sh run_reset_ctrl.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -o tb_reset_ctrl.vvp ../rtl/lib/pgv_sync2.v ../rtl/clkrst/pgv_reset_ctrl.v ../tb/tb_reset_ctrl.v
vvp -n tb_reset_ctrl.vvp
