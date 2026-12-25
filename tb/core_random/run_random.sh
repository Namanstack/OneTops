#!/bin/sh
# Random-program regression for pgv_core (needs Python 3 + Icarus).
# gen.py makes a random RV32I program + expected results from a Python model;
# tb_rand.v runs it on the core (slow bus + random PMU halts) and compares.
# Run from this folder:   sh run_random.sh 50
N=${1:-20}; R=../../rtl
iverilog -g2005 -I$R/include -I$R/core -Ptb_rand.WAIT=1 -Ptb_rand.HALT=1 -o rand.vvp \
  $R/core/rv32i_regfile.v $R/core/rv32i_decoder.v $R/core/rv32i_alu.v $R/core/rv32i_lsu.v \
  $R/core/rv32i_csr.v $R/core/pgv_core.v tb_rand.v || exit 1
p=0; f=0
for s in $(seq 1 $N); do
  python3 gen.py $s 700 > /dev/null || continue
  if vvp -n rand.vvp | grep -q "RESULT PASS"; then p=$((p+1)); else f=$((f+1)); echo "seed $s FAILED"; fi
done
echo "random programs: $p passed, $f failed"
