# SmartGrade Architecture

```
Flutter Android App  =  offline SQLite DB + PDF generator + OpenCV QR/MCQ reader + AI essay queue
Raspberry Pi Zero W  =  optional local Wi-Fi accessory (paper sensor, light sensor, LED control)
Remote AI Service    =  stateless HTTPS FastAPI proxy (backend/app/remote_ai.py) for essay grading & drafting
```

## On the Android phone

1. **Offline SQLite database (`mobile/lib/data/database.dart`, version 3):**
   - `students(id, student_code UNIQUE, full_name, created_at)`
   - `bank(id, subject, question)`
   - `papers(id, title, subject, questions, layout, created_at)`
   - `copies(token PRIMARY KEY, paper→papers CASCADE, student→students CASCADE, page, scanned, page_image_path, UNIQUE(paper, student, page))`
   - `responses(token→copies CASCADE, q, crop BLOB, mark, PRIMARY KEY(token, q))`
   - `grades(paper→papers CASCADE, student→students CASCADE, q, result, PRIMARY KEY(paper, student, q))`
   - No `corrections` table exists; essays store strictly the authoritative AI response.
2. **Per-student multi-page PDF & QR (`mobile/lib/papers/layout.dart`):**
   - A4 coordinate grid (`595 × 842` pt; 3 px/pt in `PaperReader.java` = `1785 × 2526` px).
   - Four black corner squares centered at `(24,24), (571,24), (571,818), (24,818)`.
   - Top-right `86×86 pt` QR code carrying `{"v":1,"p":<paperId>,"pg":<page>,"id":"<studentCode>","name":"<fullName>","t":"<32-hex>"}`.
   - Exports individual student PDFs, combined class PDFs, and a batch folder + pure-Dart PKZIP bundle.
3. **On-device OpenCV reader (`PaperReader.java` + `MainActivity.kt`):**
   - Lazy `OpenCVLoader.initLocal()` on background executor thread via MethodChannel `smartgrade/omr`.
   - Corner detection: downscaled blur + Otsu + morphological open + area-median, solidity, and polygon checks.
   - Perspective warp + QR decode across all 4 rotations (with Otsu & 2× upscale fallbacks).
   - Offline MCQ grading: Gaussian blur + adaptive mean threshold (`block = 145`, `C = 12`), inner 70% circle fill ratio (`<= 0.18` empty, `>= 0.55` filled). Single clear mark or blank scores immediately; double or ambiguous marks score `0` and set `needs_review = true` for teacher MCQ resolution.
   - Written/essay questions: crops JPEG per question/page; once all pages for a student arrive, `PaperStore.sync()` uploads ordered crops to `remote_ai.py` and saves the AI score directly as final.
4. **Student History & Performance (`repository.dart`, `student_profile_screen.dart`):**
   - Links every scanned QR page to the student's profile, aggregating overall average, offline MCQ average, AI essay average, subject performance bars, and chronological exam history.
5. **Optional Raspberry Pi (`pi_connection_manager.dart`, `hardware/`):**
   - Direct WebSocket (`ws://<pi-ip>:8765/?role=app`) with configurable connect timeout, heartbeat watchdog, auto-retry, and `LED_ON` / `LED_OFF` / `LED_AUTO` / `PING` commands.
   - App operates identically in Mobile-Only Mode whenever Pi is disabled or unreachable.
