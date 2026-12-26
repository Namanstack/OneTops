@echo off
REM Whole-chip sleep / wake test. Run from the sim\ folder:   .\run_top_sleep.bat
iverilog -g2012 -Wall -o tb_top_sleep.vvp -f files.f ..\tb\tb_top_sleep.v
if errorlevel 1 exit /b 1
vvp -n tb_top_sleep.vvp
