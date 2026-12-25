@echo off
REM sys test. Run from the sim\ folder:   .\run_sys.bat
iverilog -g2005 -Wall -I ..\rtl\include -o tb_sys.vvp ..\rtl\lib\pgv_sync2.v ..\rtl\aon\pgv_sys.v ..\tb\tb_sys.v
if errorlevel 1 exit /b 1
vvp -n tb_sys.vvp
