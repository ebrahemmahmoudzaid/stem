# SmartGrade architecture

```
┌──────────────────────┐   WebSocket /ws/hardware?role=device   ┌────────────────────────────────────┐
│ Raspberry Pi Zero W  │ ──────────────────────────────────────►│ FastAPI backend (Windows, 0.0.0.0) │
│ HC-SR04, LDR, LED    │ ◄────── commands (LED_ON/OFF/AUTO) ────│                                    │
│ raspberry_controller │   HTTP POST /api/hardware/events (fb)  │  api/  ── REST                     │
└──────────────────────┘                                        │  hardware/websocket_manager (hub)  │
                                                                │  services/                         │
┌──────────────────────┐   REST (students, exams, scan, ...)    │    image_service  (EXIF, storage)  │
│ Flutter Android app  │ ──────────────────────────────────────►│    omr_service    (OpenCV)         │
│ camera, UI           │ ◄── WebSocket role=client (events) ────│    grading_service (rules)         │
└──────────────────────┘                                        │    report_service (JSON/PDF)       │
                                                                │  SQLite (SQLAlchemy)               │
                                                                └────────────────────────────────────┘
```

## Scan pipeline (`POST /api/grading/scan`)

1. **image_service**: decode the upload, apply the EXIF rotation, cap at 3000 px, and re-encode as JPEG.
2. **omr_service.rectify**:
   1. Otsu inverse threshold.
   2. Find solid square contours (area, aspect, solidity and polygon checks).
   3. Pick the four outermost markers.
   4. If the marker quad is landscape, rotate the corner order by 90°.
   5. Perspective-warp to template space (5 px/mm, 1050×1485).
   6. If the dark header band is at the bottom, rotate 180°.
3. **omr_service.OMREngine**: Gaussian blur, then adaptive mean threshold (block ≈ 6 bubble radii). For each
   bubble, the dark-pixel ratio inside 72 % of the radius (this excludes the printed outline) goes to a
   `BubbleClassifier` → `empty | partial | filled` + confidence.
   * Question: exactly 1 filled and no partial → `answered`. ≥2 filled → `multiple`.
     Any partial → `needs_review`. Otherwise `blank`.
   * Student ID and Exam ID: per column, the darkest bubble must be ≥ 0.60 and ≥ 0.30 above the runner-up.
     The decision is relative because grey digits are printed inside.
   * Marks beyond the exam's question count produce a warning.
4. **grading_service.grade**: correct / wrong / unanswered / needs_review. Confidence below 0.55 is
   treated as review. `percentage = correct / total × 100`.
5. Persist the `Submission` and one `StudentAnswer` row per question. Broadcast `SCAN_COMPLETED` to the apps.

Recognition (OMR) and grading are independent modules. Grading takes plain `ExtractedAnswer`s, so another
recognizer could be dropped in.

## Shared template

`backend/app/services/sheet_template.py` defines every coordinate in millimetres. The
PDF generator (`scripts/generate_bubble_sheet.py`) and the OMR engine both import it. The test
`test_real_printed_pdf_template` rasterizes the real PDF and reads it back, which guards against drift.

## Database (SQLite)

```
students(id, student_code UNIQUE, full_name, created_at)
exams(id, title, subject, description, total_questions 1..100, choices_count 2..4, created_at)
answer_keys(id, exam_id→exams, question_number, correct_answer)      UNIQUE(exam_id, question_number)
submissions(id, student_id→students, exam_id→exams, image_path, total_questions, correct_count,
            wrong_count, unanswered_count, review_count, percentage, warnings, created_at)
student_answers(id, submission_id→submissions, question_number, selected_answer, correct_answer,
                status, confidence, manually_reviewed)
```
Columns added after v1.0 are added to existing databases at startup (`database._migrate`).
Foreign keys use `ON DELETE CASCADE`. Deleting an exam or a student removes their results.

## Mobile app structure

```
lib/main.dart, theme.dart
lib/services/  settings_service (SharedPreferences), api_service (http), hardware_service (WebSocket, auto-reconnect)
lib/screens/   splash, home_shell (bottom nav + drawer), dashboard, students, exams (+form),
               answer_key, scan (camera/gallery/upload/auto-capture), results, result_detail (review), settings
```
