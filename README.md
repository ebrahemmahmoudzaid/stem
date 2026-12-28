# SmartGrade

**Personalized English STEM Exam Creation & Automated Grading (Android)**

SmartGrade is an Android-first app backed by an **offline SQLite student database** that creates personalized, multi-page English exam PDFs (MCQ and/or essay questions) for every student, scans them back via student QR codes, grades MCQ bubbles offline on the phone, grades essays exclusively via a remote AI API, tracks every student's exam history and performance, and optionally controls a Raspberry Pi scanning accessory.

```
┌─────────────────────────── Android Phone (Flutter) ───────────────────────────┐
│ Offline SQLite Roster ─► Create English Exam (MCQ + Essay, multi-page)        │
│   ├─► Export PDFs: 1) Per-student PDF  2) Class PDF  3) Batch folder + ZIP    │
│   │     Every page carries a scannable QR with student Name, ID, Exam & Page  │
│   ├─► Camera / Gallery ─► PaperReader (OpenCV Android SDK, Java, offline)     │
│   │     ├─► MCQ bubbles: graded offline (double/ambiguous = 0 + MCQ Review)   │
│   │     └─► Essay crops: ordered across pages ─► Remote AI API (final grade)  │
│   └─► Student History & Performance (scores, MCQ vs Essay avg, subjects)      │
└──────────────▲──────────────────────────────────────────────┬─────────────────┘
               │ optional local Wi-Fi: ws://<pi-ip>:8765      │ HTTPS (essays/drafts)
┌──────────────┴──────────────┐                ┌──────────────▼─────────────────┐
│ Raspberry Pi Zero W         │                │ Remote AI Service              │
│ (OPTIONAL accessory)        │                │ backend/app/remote_ai.py       │
│ HC-SR04 paper, LDR light,   │                │ Stateless HTTPS proxy to a     │
│ LED control (ON/OFF/AUTO)   │                │ multimodal AI grading model    │
└─────────────────────────────┘                └────────────────────────────────┘
```

## Core capabilities

| Capability | Behavior |
|---|---|
| **Offline SQLite student roster** | Students (`student_code`, `full_name`), published exams, per-student pages, scanned crops, and grades live locally on the phone. |
| **Per-student multi-page PDFs** | English-only exams combining MCQ (`Choice`) and written/essay questions (`Short answer`, `Numerical`, `Essay`, `Mathematical working`) with up to 3 extra continuation pages per essay. Export options: **individual student PDF**, **combined class PDF**, and **batch per-student PDF folder + ZIP bundle**. |
| **Scannable student QR code** | Every page carries an 86×86 pt QR code encoding `{"v":1,"p":<exam>,"pg":<page>,"id":"<student_code>","name":"<full_name>","t":"<token>"}` verified against SQLite and linked directly to the student's history & performance. |
| **Offline MCQ grading** | OpenCV adaptive-threshold bubble reader runs completely offline. Clear single marks and blanks score immediately; **double or ambiguous marks score `0` and appear in the MCQ Review queue** for teacher resolution. |
| **AI-only Essay grading** | Written crops across all pages of a student's exam are submitted in order to the configured HTTPS AI API (`backend/app/remote_ai.py`). **Only the AI response is stored as the final essay score** (no teacher review or override values are stored for essays). |
| **Student History & Performance** | Tap any student on the **Students** tab (or after scanning a page) to inspect overall average, MCQ vs. AI Essay averages, subject performance bars, and chronological exam history. |
| **Optional Raspberry Pi control** | Connect over local Wi-Fi WebSocket (`ws://<pi-ip>:8765`) for `PAPER_DETECTED` auto-capture, light status, and LED control (`LED_ON` / `LED_OFF` / `LED_AUTO`). If disabled, unreachable, or powered off mid-scan, the app continues seamlessly in **Mobile-Only Mode**. |

## Quick start

1. Install dependencies: run `setup.bat` on Windows (or `pip install -r backend/requirements.txt` and `cd mobile && flutter pub get`).
2. Connect an Android phone (API 24+, ARM64) with USB debugging and run `run_mobile.bat` (or `flutter run -d <phone-id>` from `mobile/`).
3. In the app:
   - **Students** → add students to the offline SQLite database.
   - **Exams** → create an English exam (MCQ and/or Essay), select students, and publish.
   - Open the exam → export **individual student PDFs**, a **combined class PDF**, or **Export all student PDFs (folder + ZIP)**. Print on A4 at 100% scale.
   - **Scan** → scan each student's pages in any order. MCQ grades appear immediately offline (double/ambiguous marks score `0` under **MCQ Review**).
   - **Settings → Remote AI API** → enter your deployed HTTPS `remote_ai.py` URL and access token to grade queued essays automatically.

### Optional Raspberry Pi accessory

On the Pi run `python3 hardware/raspberry_controller.py`, or run `run_simulator.bat` on a PC to simulate sensors. In the app open **Raspberry Pi** from the drawer or AppBar chip, enable it, and enter `<ip>:8765`. See [docs/hardware_integration.md](docs/hardware_integration.md) and [docs/wiring_diagram.md](docs/wiring_diagram.md) for 3.3 V GPIO safety (voltage divider on HC-SR04 Echo).

### Remote AI deployment (for essay grading & question drafting)

See [docs/integrated-exams.md](docs/integrated-exams.md) for HTTPS deployment of `backend/app/remote_ai.py` and [training/README.md](training/README.md) for optional Colab fine-tuning.

## Repository map

| Path | Content |
|---|---|
| `mobile/lib/data/` | Offline SQLite schema v3 (`database.dart`) and student/history/performance queries (`repository.dart`) |
| `mobile/lib/papers/` | Multi-page PDF generator & QR codec + ZIP export (`layout.dart`), scan/MCQ/AI store (`store.dart`), question/exam editor (`editor.dart`), exam & result UI (`screen.dart`) |
| `mobile/lib/screens/` | `HomeShell`, `DashboardScreen`, `StudentsScreen`, `StudentProfileScreen`, `ScanScreen`, `HistoryScreen`, `McqReviewScreen`, `PiSettingsScreen`, `SettingsScreen` |
| `mobile/android/.../omr/PaperReader.java` | On-device OpenCV QR decoder, perspective rectifier, adaptive-threshold MCQ reader, and essay cropper |
| `mobile/android/.../MainActivity.kt` | Background-thread `smartgrade/omr` MethodChannel bridge |
| `backend/app/remote_ai.py` | Stateless HTTPS FastAPI proxy for remote multimodal AI question drafting and essay grading |
| `hardware/` | Optional Raspberry Pi Zero W WebSocket controller & PC sensor simulator |
| `training/` | Optional Google Colab fine-tuning notebooks & phone feasibility report |

## Android CI builds

- **SmartGrade Android release APK** (`.github/workflows/android-release.yml`) runs automatically on every push/PR to `main`, verifying backend/AI/hardware `pytest`, `MainActivity.kt` Kotlin/OpenCV bridge check, `flutter analyze`, `flutter test` (with Pi loopback), `PaperReader.java` QR + MCQ check (blank, marked, rotated, skewed, shadowed, double-marked), and building/verifying the ARM64 release APK (`aapt2`, `apksigner`, `libopencv_java4.so`, 16 KB ELF alignment).
- Neither CI APK contains configured AI credentials.
