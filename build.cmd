@echo off
rem Perigee one-click build for Windows. Double-click this file, or run it with
rem   build.cmd -CheckOnly     only check the environment
setlocal
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
set RC=%ERRORLEVEL%
if "%~1"=="" pause
exit /b %RC%
