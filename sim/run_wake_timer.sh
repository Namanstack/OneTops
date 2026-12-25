#!/bin/sh
# wake_timer test. Run from the sim/ folder:   sh run_wake_timer.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -o tb_wake_timer.vvp ../rtl/aon/pgv_wake_timer.v ../tb/tb_wake_timer.v
vvp -n tb_wake_timer.vvp
