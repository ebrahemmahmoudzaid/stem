# SmartGrade Readiness Status

Updated to reflect the unified SmartGrade architecture (English-only personalized MCQ + Essay exams, offline SQLite student history & performance, offline MCQ grading with double/ambiguous review, AI-only essay grading, and optional Raspberry Pi control).

## Implemented against goal

| Goal requirement | Current implementation |
|---|---|
| Generate per-student multi-page exam PDFs (MCQ + Essay, English only) | [layout.dart](../mobile/lib/papers/layout.dart) and [screen.dart](../mobile/lib/papers/screen.dart) support single-student PDF, combined class PDF, and batch per-student PDF folder + pure-Dart ZIP export, with up to 3 continuation pages per essay. |
| Scannable QR with student name & ID linked to student history & performance | Every page embeds an `86×86 pt` JSON QR (`v`, `p`, `pg`, `id`, `name`, `t`), decoded & cross-checked by [PaperReader.java](../mobile/android/app/src/main/java/com/smartgrade/smartgrade/omr/PaperReader.java) and [store.dart](../mobile/lib/papers/store.dart), linked to [StudentProfileScreen](../mobile/lib/screens/student_profile_screen.dart). |
| Offline MCQ grading with double/ambiguous marks = 0 + teacher review | `PaperReader.java` uses adaptive-threshold bubble fill ratios offline. Double/ambiguous marks score `0` (`needs_review = true`) and appear in [McqReviewScreen](../mobile/lib/screens/mcq_review_screen.dart). |
| AI-only essay grading (no teacher review values stored) | [store.dart](../mobile/lib/papers/store.dart) and [remote_ai.py](../backend/app/remote_ai.py) store the AI API response directly as the final essay score; `correction` / `corrections` tables and essay override UI are removed. |
| Offline SQLite student database | [database.dart](../mobile/lib/data/database.dart) (schema v3 with v2→v3 migration) and [repository.dart](../mobile/lib/data/repository.dart). |
| Optional Raspberry Pi control | [pi_connection_manager.dart](../mobile/lib/services/pi_connection_manager.dart), [scan_screen.dart](../mobile/lib/screens/scan_screen.dart), and [hardware/](../hardware/) provide LED/paper/light control with automatic Mobile-Only fallback. |

## Remaining real-device pilot verification

Automated CI verifies backend/AI/hardware tests, `MainActivity.kt` Kotlin/OpenCV bridge, `flutter analyze`, `flutter test`, synthetic `PaperReader.java` checks (blank, marked, rotated, skewed, shadowed, double-marked), and ARM64 release APK packaging. Before full classroom rollout, run a physical Android pilot on printed A4 multi-page exams covering:
1. Real camera lighting, shadows, erasures, faint pencil fills, and double marks across target Android phones.
2. Multi-page scanning out of order, duplicate rejection, and QR readability with various student name lengths.
3. End-to-end remote AI latency, cost, and grading accuracy using `python scripts/evaluate_grades.py validation.csv`.
4. Physical Raspberry Pi HC-SR04 + LDR + LED station tests (with 3.3 V Echo voltage divider).
