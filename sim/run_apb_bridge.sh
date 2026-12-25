#!/bin/sh
# APB bridge test at 4 clock ratios. Run from the sim/ folder:   sh run_apb_bridge.sh
set -e
for r in "10 10" "10 70" "10 10000" "70 10"; do
  set -- $r
  iverilog -g2005 -Wall -I ../rtl/include -Ptb_apb_bridge.PER_NS=$1 -Ptb_apb_bridge.AON_NS=$2 \
    -o tb_apb_bridge.vvp ../rtl/lib/pgv_sync2.v ../rtl/bus/pgv_apb_bridge.v ../tb/tb_apb_bridge.v
  vvp -n tb_apb_bridge.vvp | grep -v "^VCD"
done
