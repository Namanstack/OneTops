#!/bin/sh
# Run every test. Run from the sim/ folder:   sh run_all.sh
for t in smoke top_boot top_sleep pmu core bod bod_apb wake_timer uart apb_bridge reset_ctrl sys; do
  r=$(sh run_$t.sh 2>&1 | grep -E "^RESULT" | sort -u)
  printf "%-12s %s\n" "$t" "$r"
done
