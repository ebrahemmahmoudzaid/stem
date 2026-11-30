# SmartGrade architecture (v2: mobile-first, offline-first)

```
Flutter Android app  =  main application + processing + database + grading
Raspberry Pi Zero W  =  optional hardware accessory (paper, light, LED)
FastAPI              =  optional future synchronization backend
```

## On the phone

```
Camera / gallery
   │  (photo copied into app storage FIRST: never lost, even if a later step fails)
   ▼
ScanPipeline (lib/scan/scan_pipeline.dart)
   ├─► NativeOmrProcessor ──MethodChannel "smartgrade/omr"──► MainActivity.kt ──► OmrEngine.java (OpenCV Android SDK)
   │        background thread · returns answers, IDs, confidences, rectified preview
   ├─► grade()  (lib/grading/grading_service.dart)
   └─► LocalRepository → SQLite (lib/data/)
             students · exams · answer_keys · submissions · student_answers (+ manual review flag)

PiConnectionManager (optional) ──WebSocket──► Raspberry Pi :8765
   connection timeout · heartbeat watchdog · auto-retry · OperatingMode
```

### OMR engine on Android: why the OpenCV Android SDK
* The official **`org.opencv:opencv` AAR from Maven Central** is a prebuilt native library. Gradle downloads it
  with no CMake, NDK or compilation step.
* A Flutter OpenCV plugin (`opencv_dart`) was tried first. It **compiles OpenCV from source** during the
  build, which is slow and fragile on Windows, so it was dropped.
* `OmrEngine.java` uses only `org.opencv.core/imgproc/imgcodecs`. That API is identical on a desktop JVM, so
  the **exact file shipped in the APK is tested on desktop** (`backend/tests/test_android_omr_parity.py`)
  against the Python reference engine.

### Shared template (one coordinate system)
`backend/app/services/sheet_template.py` is the single source of truth.
* The PDF generator imports it.
* The Python OMR engine imports it.
* `scripts/export_template.py` generates `SheetTemplate.java` from it. A test fails if the generated file is
  stale.

### OMR pipeline (identical in Java and Python)
1. Grayscale. Otsu inverse threshold to find solid, square, dark blobs (area, aspect, solidity and polygon
   checks).
2. Pick the 4 outermost markers. If the marker quad is landscape, rotate the corner order by 90°.
3. Perspective-warp to template space (5 px/mm). If the dark header band is at the bottom, rotate 180°.
4. Gaussian blur, then adaptive mean threshold. For each bubble, the dark-pixel ratio inside 72 % of the
   radius.
5. Classify each bubble as `empty` (≤ 0.20), `filled` (≥ 0.60) or `partial` (in between), with a confidence.
6. Per question:
   * 1 filled and 0 partial → `answered`
   * ≥ 2 filled → `multiple`
   * any partial → `needs_review`
   * otherwise `blank`
7. Student ID and Exam ID: per column, one bubble must be ≥ 0.60 **and** ≥ 0.30 darker than the runner-up.
8. Marks beyond the exam's question count produce a warning.

### Grading
`multiple`, `needs_review` and confidence below 0.55 → **Needs Review**. These are never counted as correct.
`percentage = correct / total × 100`. A teacher's review sets the real answer, recomputes the score, and is
stored with `manually_reviewed = 1`.

### SQLite schema (on the phone)
```
students(id, student_code UNIQUE, full_name, created_at)
exams(id, title, subject, description, total_questions 1..100, choices_count 2..4, created_at)
answer_keys(id, exam_id→exams CASCADE, question_number, correct_answer)   UNIQUE(exam_id, question_number)
submissions(id, student_id→students CASCADE, exam_id→exams CASCADE, image_path, preview_path,
            total_questions, correct_count, wrong_count, unanswered_count, review_count, percentage,
            warnings, source[manual|auto|gallery], created_at)
student_answers(id, submission_id→submissions CASCADE, question_number, selected_answer, correct_answer,
                status, confidence, manually_reviewed)
```

### Screens
Splash · Dashboard (stats, mode banner, pending reviews) · Students · Exams · Answer Key · Scan (camera,
gallery, exam/student, Pi status, auto-capture) · OMR Processing (step-by-step, retry) · Result (score, bars,
per-question review, tap a question to correct it, captured and rectified images) · Scan History ·
Manual Review queue · Raspberry Pi settings · App settings (engine status, camera, optional sync URL).

## Raspberry Pi (optional)
Responsibilities: paper presence (HC-SR04), ambient light (LDR + MCP3008 or a digital module), LED on when
dark, and sending events. It does **no** OMR, grading, database or ML work. It runs a WebSocket server on
port 8765 (`hardware/smartgrade_events.EventServer`). See `hardware_integration.md`.

## FastAPI backend (optional)
Kept unchanged for future sync, cloud backup, multi-device access and administration. It also holds the
reference Python OMR engine used for parity testing and the experimental ML classifier. The app never
calls it.
