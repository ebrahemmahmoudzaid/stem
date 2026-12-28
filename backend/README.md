# SmartGrade Remote AI Backend

Stateless HTTPS-ready FastAPI service (`app/remote_ai.py`) for English question drafting (`/draft`) and handwritten essay/written grading (`/grade`).

- Offline MCQ bubble grading, per-student PDF generation, student QR verification, and the SQLite student roster all run directly on the Android phone.
- Essay scores returned by `/grade` are stored directly on the phone as the final score (no teacher override values are stored).

## Run locally (behind HTTPS proxy in production)

```sh
pip install -r requirements.txt
export SMARTGRADE_TOKEN="replace-with-high-entropy-token"
export SMARTGRADE_AI_URL="https://api.example.com/v1/chat/completions"
export SMARTGRADE_AI_KEY="provider-secret-key"
export SMARTGRADE_MODEL="vision-model-id"
python -m uvicorn app.remote_ai:app --host 127.0.0.1 --port 8010 --no-access-log
```

## Tests

```sh
pytest tests -v
```
