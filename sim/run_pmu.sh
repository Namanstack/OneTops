#!/bin/sh
# pmu test. Run from the sim/ folder:   sh run_pmu.sh
set -e
iverilog -g2012 -Wall -I ../rtl/include -o tb_pmu.vvp ../rtl/aon/pmu/pmu.sv ../rtl/aon/pmu/pmu_regs.sv ../rtl/aon/pgv_pmu.v ../tb/tb_pmu.v
vvp -n tb_pmu.vvp
