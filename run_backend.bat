@echo off
REM Starts the stateless SmartGrade Remote AI service (for English question drafting
REM and essay/written grading). Deploy behind HTTPS in production.
REM Set SMARTGRADE_TOKEN, SMARTGRADE_AI_URL, SMARTGRADE_AI_KEY, SMARTGRADE_MODEL first.
cd /d "%~dp0"
if exist .venv\Scripts\activate.bat call .venv\Scripts\activate.bat
cd backend
python -m uvicorn app.remote_ai:app --host 127.0.0.1 --port 8010 --no-access-log
