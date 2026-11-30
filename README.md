# SmartGrade

**AI-powered automated bubble-sheet grading** — *Smart Examination. Accurate Results.*

A teacher photographs a SmartGrade bubble sheet with an Android phone. The photo is
sent over local Wi-Fi to a Python backend, which reads the sheet with **OpenCV**
(OMR), grades it against the answer key, stores everything in **SQLite**, and the
app shows the score plus a per-question review. A **Raspberry Pi Zero W** with an
ultrasonic sensor, a light sensor and an LED detects when a sheet is in place and
switches on the light when it is too dark.

```
 Raspberry Pi Zero W ──Wi-Fi (WebSocket / HTTP)──►  FastAPI backend (Windows PC) ◄──REST + WebSocket── Flutter app (Android)
 HC-SR04 · LDR+MCP3008 · LED                        OpenCV OMR · grading · SQLite                    camera · results · review
```

## What's in the repo

| Path | What it is |
|---|---|
| `backend/` | FastAPI + SQLAlchemy + SQLite API, OMR engine, grading engine, reports, WebSocket hub, 41 pytest tests |
| `backend/app/services/sheet_template.py` | **The single source of truth for sheet geometry**, used by both the PDF generator and the OMR engine |
| `mobile/` | Flutter (Material 3) Android app: splash, dashboard, students, exams, answer key, camera scan, results, review, settings |
| `hardware/` | Raspberry Pi controller, Windows sensor simulator, config, wiring notes |
| `scripts/` | Bubble-sheet PDF generator, synthetic test sheet generator, ML trainer, app-icon generator, sample-data seeder, LAN-IP helper |
| `sample_data/` | Printable `smartgrade_bubble_sheet.pdf`, 5 synthetic answer sheets, the sample answer key |
| `docs/` | Architecture, API, hardware integration, wiring diagram |
| `*.bat` | Windows setup and run scripts |

## Quick start (Windows 11)

Prerequisites: Python 3.10+, Flutter SDK + Android SDK (Android Studio), an Android phone
with **USB debugging** on, and the phone and PC on the **same Wi-Fi**.

1. **Setup** (venv, Python packages, sample sheets, `flutter pub get`):
   ```bat
   setup.bat
   ```
2. **Start the backend** (binds `0.0.0.0:8000` and prints your LAN IP):
   ```bat
   run_backend.bat
   ```
   Allow Python through Windows Defender Firewall on **Private** networks when asked.
   Check `http://127.0.0.1:8000/docs` on the PC.
3. **Optional: load the demo data** (sample student 202401 *Sara Ahmed*, a 20-question exam and its key):
   ```bat
   .venv\Scripts\python scripts\seed_sample_data.py
   ```
4. **Run the app on the phone** (plugged in over USB):
   ```bat
   run_mobile.bat
   ```
   or build an APK with `run_mobile.bat apk` → `mobile\build\app\outputs\flutter-apk\app-release.apk`.
5. In the app open **Settings** and enter the URL printed in step 2, for example `http://192.168.1.23:8000`.
   **Do not use `localhost`.** On the phone, that address points to the phone itself. Tap **Test**.
6. **Print** `sample_data/smartgrade_bubble_sheet.pdf` (A4, 100 % scale, no "fit to page"), or download it from
   Settings → *Download printable bubble sheet*. Fill it in, then open **Scan**, pick the exam and student
   (or leave the student as *Read Student ID from sheet*), capture the sheet and tap **Grade sheet**.

Finding your IP manually: run `ipconfig` and use the **IPv4 Address** of the Wi-Fi adapter.

Hardware without a Pi: `run_simulator.bat demo` (or run it interactively) sends PAPER_DETECTED / LOW_LIGHT
events to the backend, and the app reacts as it would to the real device.

**Flutter: always run `flutter pub get` inside `mobile\` after cloning or pulling**, and run `flutter analyze`
from inside `mobile\`, not from the repo root. Otherwise every import shows `uri_does_not_exist` and every widget
shows as undefined, because the package files (`mobile\.dart_tool\`) are not stored in Git.

Tests: `run_tests.bat` (runs pytest, plus `flutter analyze`/`flutter test` if Flutter is installed).

## The demo flow

Open SmartGrade → **Exams** → create an exam → enter the answer key → **Students** → add a student →
**Scan** → select the exam and student → place the sheet → capture (manually, or automatically when the Pi
reports PAPER_DETECTED with auto-capture on) → upload → OpenCV reads the bubbles → grading against the key →
saved to SQLite → the **Result** screen shows the score, the correct/wrong/unanswered/needs-review counts
and the per-question review, with a PDF report.

## Bubble sheet

One fixed A4 template: 4 corner markers, a 6-digit Student ID grid, a 3-digit Exam ID grid,
100 questions in 4 columns × 25 rows, choices A–D. An exam with N questions (1–100) uses rows 1..N.
The same printed sheet works for 20, 30, 50, 75 or 100 questions. Exams can use 2–4 choices (A–B, A–C, A–D).
The Exam ID on the sheet is the exam's database id, shown as "ID 001" on the Exams screen.

## What is Computer Vision, and what is Machine Learning

| Part | Technique |
|---|---|
| Sheet detection, rotation and perspective correction | OpenCV: Otsu threshold, contour analysis, `getPerspectiveTransform` (classical CV) |
| Bubble reading | OpenCV: Gaussian blur, adaptive threshold, **fill ratio** in a circular mask, rule-based thresholds and **confidence scores** (classical CV, *not* a trained model) |
| Grading | Deterministic rules (`grading_service.py`) |
| ML (experimental, **off by default**) | `ml_classifier.py`: a nearest-centroid classifier (empty/partial/filled) behind the same `BubbleClassifier` interface. `scripts/train_bubble_classifier.py` trains it on bubble crops from **synthetic** sheets and writes `backend/app/services/bubble_centroids.json`, which is committed. Held-out accuracy is 100% on synthetic data. That number says nothing about real photos, and **no model was trained on real scanned sheets.** Enable it with `SMARTGRADE_CLASSIFIER=ml`. `/api/health` reports which classifier is active. |

The `BubbleClassifier` protocol in `omr_service.py` is the plug-in point for a future model (for example a
small CNN trained on labelled real bubble crops).

## Honest status and limitations

* **Verified here (Linux CI container):**
  * All 41 backend tests pass: CRUD, validation, grading, empty/multiple/uncertain answers, persistence,
    OMR on synthetic and perspective-distorted sheets, the rasterized real PDF, and hardware event logic.
  * Live uvicorn run: the seeder scanned all 5 sample sheets with the expected scores, and simulator events
    were relayed over WebSocket to a client.
  * `flutter analyze`: no issues. Flutter unit tests pass.
* **Not verified here:**
  * The APK was **not** built: the container could not download the Android SDK. Build it on Windows with
    `run_mobile.bat apk`.
  * The app was not run on a physical phone.
  * OMR was tested on synthetic images only, **not on real phone photos** of printed sheets. Expect to tune
    `FillRatioClassifier` thresholds (`empty_max=0.20`, `filled_min=0.60`) after the first real scans.
* **Hardware is simulated only.** The Pi controller code has not been run on a Raspberry Pi, and no sensors
  were physically tested.
* The OMR engine reads **only the SmartGrade template**. It does not recognise arbitrary bubble sheets.
* Questions with several marks, partial marks or low confidence are marked **Needs Review** and are never
  counted as correct until a teacher resolves them. On the Result screen, tap a question and pick what is on the
  paper (`PATCH /api/grading/results/{id}/answers/{q}`). The score is recalculated and the row is marked as
  teacher-corrected.
* No authentication. Plain HTTP on the LAN (cleartext is enabled in the Android app for development only).
* The ultrasonic sensor detects an object (a sheet on a clipboard or board) inside a distance threshold. A
  flat sheet lying on a table is not measurable by distance. See `docs/hardware_integration.md`.
