@echo off
REM pmu test. Run from the sim\ folder:   .\run_pmu.bat
iverilog -g2012 -Wall -I ..\rtl\include -o tb_pmu.vvp ..\rtl\aon\pmu\pmu.sv ..\rtl\aon\pmu\pmu_regs.sv ..\rtl\aon\pgv_pmu.v ..\tb\tb_pmu.v
if errorlevel 1 exit /b 1
vvp -n tb_pmu.vvp
