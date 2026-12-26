# SmartGrade

**Integrated high school STEM exams**

Open **Dashboard → Integrated exams** to create a paper, print personalized QR pages and review results. Android handles PDF generation, scanning and bubble grading offline. Question generation, rubric drafts and handwritten response grading use a separately deployed remote AI service. Written grading waits for connectivity.

See the [setup, classroom workflow and validation guide](docs/integrated-exams.md) and [sample integrated paper](sample_data/integrated_example.pdf). Real classroom accuracy has yet to be demonstrated.

## Original bubble-sheet workflow

SmartGrade v2 is **mobile-first and offline-first**. The Android app is the whole system: it
photographs the sheet, reads it with **OpenCV on the phone**, grades it, stores everything in
**SQLite on the phone**, and shows the results and the per-question review. It needs **no internet,
no server and no Raspberry Pi**.

```
┌──────────────────────── Android phone (Flutter app) ────────────────────────┐
│ Camera / gallery ─► OMR (OpenCV Android SDK, Java) ─► Grading (Dart) ─► SQLite │
│                         ▲ MethodChannel "smartgrade/omr"                        │
│ Screens: dashboard · students · exams · answer keys · scan · OMR processing ·  │
│          results · manual review · scan history · Pi settings · app settings  │
└───────────────▲──────────────────────────────────────────────────────────────┘
                │ optional, local Wi-Fi: WebSocket ws://<pi-ip>:8765
┌───────────────┴──────────────┐          ┌──────────────────────────────────────┐
│ Raspberry Pi Zero W          │          │ FastAPI server (optional, future)     │
│ (OPTIONAL accessory)         │          │ sync / backup / multi-device / admin  │
│ paper (HC-SR04), light (LDR),│          │ not used by the app for grading       │
│ LED. No OMR, no grading, no DB│          └──────────────────────────────────────┘
└──────────────────────────────┘
```

| Role | Component |
|---|---|
| Main application, processing, database, grading | **Flutter Android app** (`mobile/`) |
| Optional hardware accessory | **Raspberry Pi Zero W** (`hardware/`): paper detection, light level, LED only |
| Optional future sync service | **FastAPI** (`backend/`): kept intact, never required |

## Operating modes

The mode is shown at all times in the app bar, on the dashboard and on the Scan screen.

| Indicator | Meaning |
|---|---|
| **Mobile-Only Mode** | Raspberry Pi turned off in settings. The phone camera does everything. |
| **Raspberry Pi Connected** | Paper and light events arrive. Auto-capture can run on `PAPER_DETECTED`. Manual capture is still available. |
| **Raspberry Pi Disconnected** | The Pi is enabled but unreachable, timed out, or stopped sending heartbeats. The app works in Mobile-Only Mode and retries in the background. |

The Pi connection manager (`mobile/lib/services/pi_connection_manager.dart`):
* applies a configurable **connection timeout** (2–20 s);
* runs a **heartbeat watchdog**: the app pings every 5 s, and silence for about 3 timeouts means disconnected;
* **retries automatically** and never throws to the UI;
* doesn't affect a scan if the Pi drops mid-scan, because the photo is already saved on the phone and OMR
  doesn't depend on the Pi.

## Quick start (Windows 11 + Android phone)

1. `setup.bat` installs the Python tools and Flutter packages.
2. Connect the phone over USB with USB debugging enabled, then run `run_mobile.bat`. To build an APK instead:
   `run_mobile.bat apk` → `mobile\build\app\outputs\flutter-apk\app-release.apk`.
   *The first build downloads the OpenCV Android SDK (`org.opencv:opencv:4.13.0`) from Maven Central.*
3. Print `sample_data/smartgrade_bubble_sheet.pdf` on A4 at 100 % scale.
4. In the app: **Exams** → create an exam → enter the answer key → **Students** → add a student → **Scan** →
   select the exam (and the student, or let the app read the Student ID bubbles) → capture → **Grade sheet**.
   Everything runs on the phone, so this also works in airplane mode.

**Optional Raspberry Pi:** on the Pi run `python3 hardware/raspberry_controller.py`. It prints the address to
enter. In the app open **Raspberry Pi** settings, enable it and enter `<pi-ip>:8765`. To test without a Pi,
run `run_simulator.bat` on the PC and enter `<pc-ip>:8765`.

**Optional server:** `run_backend.bat` starts the FastAPI service. It's kept for future sync and backup;
the app doesn't need it.

### Flutter notes
* **Run it on an Android phone or emulator, not on Windows.** `flutter run` may pick the Windows desktop target
  if no phone is connected. Use `flutter devices`, then `flutter run -d <phone-id>`. On desktop the app only
  shows instructions, because the camera, the OpenCV reader and the database plugin are Android-only.
* Run `flutter pub get` inside `mobile\` after every clone or pull, and run `flutter analyze` from `mobile\`.
  Otherwise every import fails with `uri_does_not_exist`.
* Release builds use R8. `mobile/android/app/proguard-rules.pro` keeps the OpenCV JNI classes.
* The OpenCV library covers all CPU types, which makes a large APK. Use `flutter build apk --split-per-abi`
  for smaller per-device APKs.

## Repository map

| Path | Content |
|---|---|
| `mobile/lib/omr/` | Dart side of the OMR bridge (`NativeOmrProcessor`) |
| `mobile/android/app/src/main/java/.../omr/OmrEngine.java` | **On-device OMR engine** (OpenCV Java API). A port of the Python engine. |
| `mobile/android/.../omr/SheetTemplate.java` | Template coordinates, **generated** from the Python template by `scripts/export_template.py` |
| `mobile/android/.../MainActivity.kt` | MethodChannel `smartgrade/omr`. Runs OMR on a background thread. |
| `mobile/lib/grading/` | Grading engine (Dart port, independent of OMR) |
| `mobile/lib/data/` | SQLite schema and `LocalRepository` (students, exams, keys, submissions, answers, review flags) |
| `mobile/lib/scan/scan_pipeline.dart` | Save image → OMR → identify student → grade → store |
| `mobile/lib/services/pi_connection_manager.dart` | Optional Pi link: timeout, heartbeat, retry, operating mode |
| `backend/app/services/sheet_template.py` | **Single source of truth** for sheet geometry (PDF generator + both OMR engines) |
| `backend/` | Optional FastAPI server and the reference Python OMR engine |
| `hardware/` | Pi controller (WebSocket server), Windows simulator, wiring |
| `scripts/` | PDF/sheet generators, template export, fixture and bridge checks, ML trainer, icon |

## What is Computer Vision and what is Machine Learning

| Part | Technique |
|---|---|
| Sheet detection, marker finding, rotation and perspective correction, bubble fill ratios | **Classical Computer Vision** (OpenCV): Otsu and adaptive thresholding, contours, `getPerspectiveTransform` |
| Bubble decision and confidence | Rule-based thresholds on fill ratios. **Not a trained model.** |
| Grading | Deterministic rules |
| Experimental ML | A nearest-centroid classifier in the **Python backend only**, trained on synthetic data only. Not on the phone. |

Uncertain, partial or multiple marks are **never turned into an answer**. They're flagged **Needs Review**,
don't count as correct, and show up in the **Manual Review** screen for the teacher to decide.

## Testing and honest status

What was run (Linux container):

| Suite | Result | Covers |
|---|---|---|
| `backend` pytest | **49 passed** | API, grading, OMR, DB, hardware logic, the **Pi WebSocket server**, and **Java-vs-Python OMR parity** |
| Android OMR parity (in pytest) | identical decisions on **1,650 question readings** (flat, photo-distorted, rotated 90/180°, blank, no-marker, real-PDF raster) | The **exact Java engine** shipped in the APK, run on a desktop JVM with OpenCV 4.9 |
| `scripts/check_android_bridge.py` | **passed** | `MainActivity.kt` compiled with Kotlin 2.1 and the real OpenCV classes, then `status` and `processSheet` called like Flutter does (success and 3 error paths) |
| `flutter test` | **28 passed** (3 consecutive runs) | All 10 requested scenarios (below) |
| `flutter analyze` | no issues | |

Flutter scenarios (`mobile/test/`):
1. Works with the Pi connected (`pi_connection_test`, `scan_pipeline_test`).
2. Works with the Pi disconnected or unreachable.
3. Works without internet. The scan runs inside a zone where every HTTP client creation fails.
4. A connection timeout switches to Mobile-Only Mode (a hung Pi that accepts TCP but never answers).
5. The Pi powers off **during** OMR. Processing finishes and the result is saved.
6. Camera scanning without a Pi.
7. OMR runs locally. The pipeline is fed **real Java OpenCV engine output** for the 5 sample sheets.
8. Grading works without FastAPI.
9. SQLite data persists after closing and reopening the database, including manual review.
10. Multiple and partial marks are flagged, never invented, and never counted correct.

**Not verified (no Android SDK or device in the build environment):**
* The APK has **not been built** and the app has **not run on a phone**. In particular:
  * the Gradle build itself (AGP and the OpenCV AAR download);
  * `OpenCVLoader.initLocal()` and OpenCV native loading on a real device;
  * the camera, and OMR on **real photos** of printed sheets.

  The Kotlin/Java code was compiled and exercised on desktop OpenCV 4.9; the app uses the 4.10 Android AAR.
  Expect to tune the fill thresholds (`0.20` / `0.60` in `OmrEngine.java` and `omr_service.py`) after the
  first real scans.
* The Raspberry Pi code has only been tested with the simulator, never on a Pi or physical sensors.

## Hardware safety (summary)

The Pi Zero W GPIO uses **3.3 V**. The HC-SR04 **Echo pin outputs 5 V and needs a voltage divider**
(1 kΩ / 2 kΩ) or a level shifter. The Pi has **no analog input**, so an analog LDR needs an **MCP3008**
(or use a digital LDR module). See `docs/wiring_diagram.md`. All GPIO code lives in `hardware/` only.

## Handwriting model training

Start with [public-data training in Colab](https://colab.research.google.com/github/ebrahemmahmoudzaid/stem/blob/main/training/SmartGrade_Public_Training.ipynb) for English handwriting, essay scores and mathematical answers. Use the [classroom-data notebook](training/SmartGrade_Colab.ipynb) and [training guide](training/README.md) to fine-tune and evaluate image transcription and rubric scoring. The optional grading model can be served separately from question generation.

## Android CI builds

- **SmartGrade Android release APK** (`.github/workflows/android-release.yml`) runs automatically on every push to `main` (and runs checks on pull requests to `main`, plus manual dispatch). Before publishing, it gates the release on:
  - exported Java template check (`scripts/export_template.py --check`),
  - backend `pytest` suite including Java-vs-Python OMR parity (`test_android_omr_parity.py`),
  - Android `MethodChannel` bridge check (`scripts/check_android_bridge.py`, including `MainActivity` construction before `OpenCVLoader.initLocal()`),
  - `flutter analyze`, `flutter test` (with Pi loopback test), and `PaperReader` verification on the exported integrated exam PDF (`scripts/check_paper.py`),
  - building the debug-signed **ARM64 release APK** (`minSdk 24`, OpenCV `4.13.0`), checking `aapt2` badging, `apksigner verify`, `lib/arm64-v8a/libopencv_java4.so` presence, and 16 KB ELF alignment.
  Passing runs upload a 30-day workflow artifact and (on pushes to `main`) publish a GitHub Release tagged `main-<short_sha>` marked **Latest**.
- **SmartGrade Android debug APK** (`.github/workflows/android-debug.yml`) remains available as a manual workflow for ARM64 debug builds (retained for seven days).

Neither APK contains configured AI credentials.
