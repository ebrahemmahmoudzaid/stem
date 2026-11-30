@echo off
cd /d "%~dp0"
if exist .venv\Scripts\activate.bat call .venv\Scripts\activate.bat
cd backend
REM includes the Android OMR parity tests (Java engine vs Python) when javac + the OpenCV jar are present
python -m pytest -v
cd ..\mobile
where flutter >nul 2>nul && (call flutter pub get && call flutter analyze & call flutter test)
