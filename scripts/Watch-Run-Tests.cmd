@echo off
setlocal EnableExtensions
title Watch - Run all PC script tests
where powershell >nul 2>nul
if errorlevel 1 (
  echo Windows PowerShell was not found on this PC.
  pause
  exit /b 1
)
set FAILED=0
echo.
echo === YouTube tests ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-YouTube.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === YouTube send test (needs ffmpeg, about a minute) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-YouTubeSync.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === YouTube videos saved by hand (Downloads; needs ffmpeg, about a minute) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-YouTubeSaved.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Collection order test (release / story; send part needs ffmpeg) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-CollectionOrder.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Remove-watched test ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-RemoveWatched.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Titles removed in the Watch app: movies, episodes, whole shows, YouTube, in parts ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-AppRemovals.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Watch-safe rules tests ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-WatchSafe.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Encoder test: graphics chip + libx264 fallback (needs ffmpeg, about 2 minutes) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-Encoder.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Library tags: which library each title comes from (send part needs ffmpeg) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-LibraryTags.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Shrink Video: sizes, 60 to 30, shrunk copies sent by Sync (needs ffmpeg, about 2 minutes) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-ShrinkVideo.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Long videos in parts + YouTube in every tool (needs ffmpeg, about 3 minutes) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-LongVideos.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Long videos in parts in EVERY case: each library, quality, tool, the last check (needs ffmpeg, about 4 minutes) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-PartsEveryCase.ps1"
if errorlevel 1 set FAILED=1
echo.
echo === Library tools tests (rules only) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Test-LibraryTools.ps1" -RulesOnly
if errorlevel 1 set FAILED=1
echo.
if "%FAILED%"=="1" (
  echo SOME TESTS FAILED. Scroll up and look for lines starting with FAIL.
) else (
  echo ALL TESTS PASSED.
)
echo.
pause
endlocal
