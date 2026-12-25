#!/bin/sh
# bod_apb test. Run from the sim/ folder:   sh run_bod_apb.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -o tb_bod_apb.vvp ../rtl/aon/bod_digital.v ../rtl/aon/pgv_bod_apb.v ../tb/tb_bod_apb.v
vvp -n tb_bod_apb.vvp
