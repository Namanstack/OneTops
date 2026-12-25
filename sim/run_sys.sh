#!/bin/sh
# sys test. Run from the sim/ folder:   sh run_sys.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -o tb_sys.vvp ../rtl/lib/pgv_sync2.v ../rtl/aon/pgv_sys.v ../tb/tb_sys.v
vvp -n tb_sys.vvp
