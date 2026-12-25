@echo off
REM Whole-chip boot test. Run from the sim\ folder:   .\run_top_boot.bat
iverilog -g2005 -Wall -o tb_top_boot.vvp -f files.f ..\tb\tb_top_boot.v
if errorlevel 1 exit /b 1
vvp -n tb_top_boot.vvp
