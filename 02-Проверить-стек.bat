@echo off
setlocal
chcp 65001 >nul
set "ROOT=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\check-stack.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (echo [PASS] Check complete.) else (echo [FAIL] Check failed, code %RC%. See logs folder.)
echo.
if /I not "%VOICE_STUDIO_NO_PAUSE%"=="1" pause
exit /b %RC%
