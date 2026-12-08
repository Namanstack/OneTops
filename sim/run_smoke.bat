@echo off
REM Whole-chip smoke test on Windows. Run from the sim\ folder:   run_smoke.bat
iverilog -g2005 -Wall -o tb_top_smoke.vvp -f files.f ..\tb\tb_top_smoke.v
if errorlevel 1 exit /b 1
vvp -n tb_top_smoke.vvp
REM Waveform: gtkwave tb_top_smoke.vcd
