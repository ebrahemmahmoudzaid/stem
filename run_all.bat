@echo off
REM Starts the backend in its own window, then launches the Flutter app.
cd /d "%~dp0"
start "SmartGrade Backend" cmd /k run_backend.bat
timeout /t 5 >nul
call run_mobile.bat
