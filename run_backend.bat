@echo off
REM Starts the SmartGrade API on all interfaces (0.0.0.0:8000) so the phone can reach it over Wi-Fi.
cd /d "%~dp0"
if exist .venv\Scripts\activate.bat call .venv\Scripts\activate.bat
python scripts\show_ip.py
echo If the phone cannot connect, allow Python through Windows Defender Firewall (Private networks),
echo or run once as admin:  netsh advfirewall firewall add rule name="SmartGrade 8000" dir=in action=allow protocol=TCP localport=8000
echo API docs: http://127.0.0.1:8000/docs
cd backend
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
