@echo off
cd /d "%~dp0"
set "STAGING=%LOCALAPPDATA%\LoopSegmentsLanStaging"
set "PS_EXE=pwsh.exe"
where pwsh.exe >nul 2>&1 || set "PS_EXE=powershell.exe"
%PS_EXE% -NoProfile -ExecutionPolicy Bypass -File "%~dp0Sync-FromPhoneLAN.ps1" -Watch %*
if exist "%STAGING%\lan-watch-cleanup.ps1" (
  %PS_EXE% -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%STAGING%\lan-watch-cleanup.ps1"
)
