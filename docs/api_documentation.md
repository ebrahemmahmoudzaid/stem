# SmartGrade REST / WebSocket API (optional server)

> Since v2 the Android app works fully offline and **does not call this API**. The FastAPI server is kept
> for future sync, backup, multi-device access and administration, and as the reference OMR implementation.
> The Raspberry Pi now talks to the app directly (see `hardware_integration.md`). The `/ws/hardware` hub
> below is only used with the controller's optional `--backend` flag.

Base URL: `http://<PC-LAN-IP>:8000`. Interactive docs: `/docs` (Swagger), `/redoc`.
Errors are returned as `{"detail": "..."}` with 400, 404, 409, 422 or 500.

## Health and dashboard
| Method | Path | Notes |
|---|---|---|
| GET | `/api/health` | `{"status":"ok", ...}` |
| GET | `/api/dashboard/stats` | `total_students, total_exams, total_submissions, average_score` |
| GET | `/api/template/sheet.pdf` | printable bubble sheet |

## Students
| Method | Path | Body |
|---|---|---|
| GET | `/api/students?search=` | |
| POST | `/api/students` | `{"student_code":"202401","full_name":"Sara Ahmed"}` → 201 (409 if the code already exists) |
| GET | `/api/students/{id}` | |
| PUT | `/api/students/{id}` | any of `student_code`, `full_name` |
| DELETE | `/api/students/{id}` | 204 |

`student_code`: 1–32 characters, letters, digits, `-` or `_`. To have the code read from the sheet, use the 6 digits bubbled on the sheet.

## Exams
| Method | Path | Body |
|---|---|---|
| GET | `/api/exams` | each item has `has_answer_key` |
| POST | `/api/exams` | `{"title","subject","description","total_questions":1..100,"choices_count":2..4}` |
| GET / PUT / DELETE | `/api/exams/{id}` | PUT trims answer-key entries that no longer fit |
| POST | `/api/exams/{id}/answer-key` | `{"answers":["A","C",...]}` or `{"answers":{"1":"A","2":"C"}}`. It must cover every question. Returns 422 with a list of errors. |
| GET | `/api/exams/{id}/answer-key` | `{"exam_id","total_questions","answers":{"1":"A",...}}` |

## Grading
`POST /api/grading/scan` (multipart/form-data)

| Field | Required | Meaning |
|---|---|---|
| `image` | yes | JPEG/PNG photo of the sheet |
| `exam_id` | no* | if omitted, read from the sheet's Exam ID bubbles |
| `student_id` | no | database id. Alternatively send `student_code`. If both are omitted, the Student ID is read from the sheet bubbles. |

Response `201`:
```json
{"id":7,"student_id":1,"exam_id":1,"student_code":"202401","student_name":"Sara Ahmed",
 "exam_title":"Sample Math Quiz","total_questions":20,"correct_count":16,"wrong_count":3,
 "unanswered_count":1,"review_count":0,"percentage":80.0,"score":"16/20","warnings":[],
 "created_at":"...","answers":[{"question_number":1,"selected_answer":"A","correct_answer":"A",
 "status":"correct","confidence":1.0}, ...]}
```
`status` ∈ `correct | wrong | unanswered | needs_review`. For multiple marks, `selected_answer` lists them, for example `"A/C"`.
Errors: 400 invalid image · 404 exam/student not found · 409 no answer key · 422 markers not found/IDs unreadable.

| Method | Path |
|---|---|
| GET | `/api/grading/results?exam_id=&student_id=` (summaries, newest first) |
| GET | `/api/grading/results/{id}` (with `answers`) |
| GET | `/api/grading/results/{id}/report.pdf` |
| PATCH | `/api/grading/results/{id}/answers/{q}` with body `{"selected_answer":"B"}` or `{"selected_answer":null}` (blank). This is the teacher's review: status becomes correct, wrong or unanswered, the counts and percentage are recalculated, `manually_reviewed` is set to true, and `RESULT_UPDATED` is broadcast. |
| DELETE | `/api/grading/results/{id}` |

## Hardware
| Method | Path | Notes |
|---|---|---|
| WS | `/ws/hardware?role=device&device_id=X` | Raspberry Pi sends events and receives commands |
| WS | `/ws/hardware?role=client` | the app receives events, `DEVICE_STATUS` and `SCAN_COMPLETED`, and sends `{"command":...}` |
| POST | `/api/hardware/events` | HTTP fallback for device events |
| POST | `/api/hardware/command` | `{"command":"LED_ON"}` |
| GET | `/api/hardware/status` | last known device state |

The event contract is in `hardware_integration.md`.
