@echo off
REM uart test. Run from the sim\ folder:   .\run_uart.bat
iverilog -g2005 -Wall -I ..\rtl\include -o tb_uart.vvp ..\rtl\periph\pgv_uart.v ..\tb\tb_uart.v
if errorlevel 1 exit /b 1
vvp -n tb_uart.vvp
