@echo off
REM Pretends to be the Raspberry Pi accessory (WebSocket server on port 8765).
REM In the phone app: Raspberry Pi settings -> enter <this-PC-IP>:8765
REM   run_simulator.bat        interactive (p/r/d/l/s/x/q)
REM   run_simulator.bat demo   scripted sequence
cd /d "%~dp0"
if exist .venv\Scripts\activate.bat call .venv\Scripts\activate.bat
echo If the phone cannot connect, allow Python through Windows Defender Firewall (Private networks).
if /I "%1"=="demo" (python hardware\sensor_simulator.py --demo) else (python hardware\sensor_simulator.py)
