@echo off
setlocal EnableExtensions
title Watch - Build and test the app
cd /d "%~dp0.."
if not exist logs mkdir logs
set "LOG=logs\session13-build.log"
echo.
echo This checks the app code. It runs the tests and builds the app.
echo It does NOT touch your phone. The first time it can take 10 minutes or more.
echo Everything is also saved in %LOG%
echo.
set "PSModulePath="
powershell -NoProfile -ExecutionPolicy Bypass -Command "cmd /c 'gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug 2>&1' | Tee-Object -FilePath '%LOG%'; exit $LASTEXITCODE"
if errorlevel 1 (
  echo.
  echo ==================================================
  echo  FAILED. Just tell Claude: it failed. Claude reads the log.
  echo ==================================================
) else (
  echo.
  echo ==================================================
  echo  PASSED. The tests passed and the app built.
  echo ==================================================
)
echo.
pause
endlocal
