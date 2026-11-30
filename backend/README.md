# SmartGrade backend (optional)

> The Android app (v2) grades sheets offline on the phone and does not need this server. It's kept as
> the future sync/backup service and as the **reference OMR engine**: the Android Java engine is tested
> against it in `tests/test_android_omr_parity.py`.

FastAPI + SQLAlchemy 2 + SQLite + OpenCV.

```bash
pip install -r requirements.txt
uvicorn app.main:app --host 0.0.0.0 --port 8000     # from backend/
python -m pytest -q                                   # 41 tests
python ../scripts/train_bubble_classifier.py          # retrain experimental ML model (synthetic data)
```

Interactive API docs: `http://<host>:8000/docs`.

## Layout

```
app/
  main.py                 FastAPI app, CORS, global error handler
  database.py             engine/session (SMARTGRADE_DB_URL, SMARTGRADE_UPLOAD_DIR env overrides)
  models/                 Student, Exam, AnswerKey, Submission, StudentAnswer
  schemas/                Pydantic validation (1-100 questions, 2-4 choices, ...)
  api/                    students, exams (+answer key), grading, system (health, stats, hardware, ws)
  services/
    sheet_template.py     shared sheet geometry (PDF generator + OMR)
    omr_service.py        OpenCV OMR + BubbleClassifier interface
    ml_classifier.py      experimental centroid classifier (off by default)
    grading_service.py    pure grading rules
    image_service.py      EXIF fix, size limits, upload storage
    report_service.py     JSON summaries + PDF report (reportlab)
  hardware/websocket_manager.py   device/client WebSocket hub
uploads/                  stored sheet photos
tests/                    pytest suite
```

## Environment variables

| Var | Default |
|---|---|
| `SMARTGRADE_DB_URL` | `sqlite:///backend/smartgrade.db` |
| `SMARTGRADE_UPLOAD_DIR` | `backend/uploads` |
| `SMARTGRADE_CLASSIFIER` | unset (fill-ratio rules). `ml` enables the experimental classifier if a model file exists. |

See `../docs/api_documentation.md` for every endpoint.
