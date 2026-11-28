@echo off
setlocal
echo ====================================================
echo   TokenPulse Windows NSIS ^& Portable .exe Builder
echo ====================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\build-win.ps1"
if errorlevel 1 (
  echo.
  echo [ERROR] Build failed. See error messages above.
  pause
  exit /b 1
)
echo.
echo [OK] Build complete! Opening dist folder...
explorer "%~dp0dist"
pause
