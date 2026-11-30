@echo off
REM Simulates the Raspberry Pi sensors against the local backend.
REM   run_simulator.bat        interactive (p/r/d/l/s/q)
REM   run_simulator.bat demo   scripted sequence
cd /d "%~dp0"
if exist .venv\Scripts\activate.bat call .venv\Scripts\activate.bat
if /I "%1"=="demo" (python hardware\sensor_simulator.py --server 127.0.0.1:8000 --demo) else (python hardware\sensor_simulator.py --server 127.0.0.1:8000)
