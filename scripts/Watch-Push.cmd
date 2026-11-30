@echo off
cd /d "%~dp0.."
echo Sending the Watch project to GitHub (branch watch)...
git push origin watch
if errorlevel 1 (
  echo.
  echo FAILED - tell Claude what the lines above say.
) else (
  echo.
  echo DONE - the project is saved on GitHub.
)
pause
