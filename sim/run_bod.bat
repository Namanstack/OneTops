@echo off
REM BOD block test. Run from the sim\ folder:   .\run_bod.bat
iverilog -g2005 -Wall -o tb_bod.vvp ..\rtl\aon\bod_digital.v ..\tb\tb_bod.v
if errorlevel 1 exit /b 1
vvp -n tb_bod.vvp
REM Waveform: gtkwave tb_bod.vcd
