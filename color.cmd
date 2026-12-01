@echo off
setlocal
cd /d "%~dp0"
if "%~1"=="" (
  set /p HEX="Enter colour as RRGGBB (e.g. ff8000): "
) else (
  set "HEX=%~1"
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0A09F-Mouse.ps1" color %HEX%
endlocal
