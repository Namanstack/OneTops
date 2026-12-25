@echo off
REM wake_timer test. Run from the sim\ folder:   .\run_wake_timer.bat
iverilog -g2005 -Wall -I ..\rtl\include -o tb_wake_timer.vvp ..\rtl\aon\pgv_wake_timer.v ..\tb\tb_wake_timer.v
if errorlevel 1 exit /b 1
vvp -n tb_wake_timer.vvp
