@echo off
rem Malort Party: double-click to install the mod into Machine Party.
if not exist "%~dp0files\installer.ps1" (
  echo Some files are missing. Right-click the zip you downloaded, choose "Extract All...",
  echo then open the extracted folder and double-click "Install Malort Party" again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\installer.ps1"
