@echo off
REM SmartGrade - one-time setup on Windows 11
setlocal
cd /d "%~dp0"
echo === Checking tools ===
where python >nul 2>nul || (echo [ERROR] Python not found. Install Python 3.10+ from python.org and tick "Add to PATH". & exit /b 1)
python --version
where git >nul 2>nul && git --version || echo [WARN] git not found (optional)
where flutter >nul 2>nul && (call flutter --version) || echo [WARN] Flutter not found - needed only to build/run the mobile app.

echo === Python virtual environment ===
if not exist .venv (python -m venv .venv || exit /b 1)
call .venv\Scripts\activate.bat
python -m pip install --upgrade pip
pip install -r backend\requirements.txt || exit /b 1
pip install -r hardware\requirements-sim.txt

echo === Generating bubble sheet + synthetic test sheets ===
python scripts\generate_bubble_sheet.py
python scripts\generate_test_sheets.py

echo === Flutter packages ===
where flutter >nul 2>nul && (pushd mobile & call flutter pub get & popd)

echo.
echo Setup complete. Next: run_backend.bat  (then run_mobile.bat)
python scripts\show_ip.py
endlocal
