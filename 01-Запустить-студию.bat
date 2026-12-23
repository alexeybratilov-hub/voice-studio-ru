@echo off
setlocal
set "ROOT=%~dp0"
set "APP=%ROOT%app"
if not exist "%APP%\Speech-Studio.exe" (
  echo [ERROR] Speech-Studio.exe not found in "%APP%".
  pause
  exit /b 1
)
pushd "%APP%"
start "" "%APP%\Speech-Studio.exe"
popd
exit /b 0
