@echo off
rem Malort Party: double-click to remove the mod and go back to the normal game.
if not exist "%~dp0files\installer.ps1" (
  echo Some files are missing. Extract the whole zip first, then try again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\installer.ps1" -Uninstall
