#!/bin/sh
# uart test. Run from the sim/ folder:   sh run_uart.sh
set -e
iverilog -g2005 -Wall -I ../rtl/include -o tb_uart.vvp ../rtl/periph/pgv_uart.v ../tb/tb_uart.v
vvp -n tb_uart.vvp
