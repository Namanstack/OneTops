@echo off
REM Run every test. Run from the sim\ folder:   .\run_all.bat
for %%T in (smoke top_boot top_sleep pmu core bod bod_apb wake_timer uart apb_bridge reset_ctrl sys) do (
  echo ===== %%T
  call run_%%T.bat 2>&1 | findstr /B /C:"RESULT" /C:"FAIL"
)
