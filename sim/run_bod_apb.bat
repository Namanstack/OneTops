@echo off
REM bod_apb test. Run from the sim\ folder:   .\run_bod_apb.bat
iverilog -g2005 -Wall -I ..\rtl\include -o tb_bod_apb.vvp ..\rtl\aon\bod_digital.v ..\rtl\aon\pgv_bod_apb.v ..\tb\tb_bod_apb.v
if errorlevel 1 exit /b 1
vvp -n tb_bod_apb.vvp
