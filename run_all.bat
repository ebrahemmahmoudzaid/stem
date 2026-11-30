@echo off
REM SmartGrade v2 is a standalone offline Android app: the backend is NOT needed.
REM This just builds/runs the app. Optional extras:
REM   run_simulator.bat  - fake Raspberry Pi for testing the accessory features
REM   run_backend.bat    - optional FastAPI server (future sync/backup)
cd /d "%~dp0"
call run_mobile.bat %*
