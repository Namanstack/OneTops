@echo off
REM reset_ctrl test. Run from the sim\ folder:   .\run_reset_ctrl.bat
iverilog -g2005 -Wall -I ..\rtl\include -o tb_reset_ctrl.vvp ..\rtl\lib\pgv_sync2.v ..\rtl\clkrst\pgv_reset_ctrl.v ..\tb\tb_reset_ctrl.v
if errorlevel 1 exit /b 1
vvp -n tb_reset_ctrl.vvp
