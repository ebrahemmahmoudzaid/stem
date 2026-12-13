# SmartGrade classroom readiness review

Reviewed against the three requested outcomes and the offline Android design in the [README](../README.md). This review interprets a test paper as a printable exam containing questions, and written tests as handwritten responses requiring marks. No separate marking rubric or required accuracy target was found in the repository.

## Decision

Use the multiple-choice workflow in a supervised pilot with independent teacher marking. Keep official grades separate until the checks below pass.

| Requirement | Current evidence | Gap |
|---|---|---|
| Grade physical exams | Android OpenCV reads the SmartGrade template. Dart scores one answer per question, flags uncertain marks and supports teacher corrections in SQLite. Exams allow 1–100 questions and 2–4 choices. | No demonstrated accuracy on classroom papers. Identity and invalid-mark handling can lead to incorrect scores. Arbitrary exam layouts are unsupported. |
| Generate test papers | [Python generator](../scripts/generate_bubble_sheet.py) produces the [blank answer sheet](../sample_data/smartgrade_bubble_sheet.pdf). The [exam editor](../mobile/lib/screens/exams_screen.dart) captures exam settings. | Teachers cannot compose question text, assign marks, add writing space or export a matching question paper and key from Android. |
| Grade handwriting with a trained model | [Experimental Python trainer](../scripts/train_bubble_classifier.py) uses synthetic bubble crops to classify empty, partial and filled marks. The Android reader uses thresholds. | No handwriting recognition, rubric scoring, written-response dataset, trained written-answer model or evaluation of teacher agreement was found. |

## Grading risks to address first

1. **A result can be assigned to the wrong student or exam.** [ScanPipeline](../mobile/lib/scan/scan_pipeline.dart#L109) adds warnings and saves the grade. The [review query](../mobile/lib/data/repository.dart#L239) filters by question review count. Scan an unambiguous sheet for student A with B selected, then repeat with the wrong exam. Both should require explicit resolution before a grade is recorded. Preserve the image for reassignment.
2. **Unused columns can hide a second mark.** [OmrEngine](../mobile/android/app/src/main/java/com/smartgrade/smartgrade/omr/OmrEngine.java#L322) reads only the configured choices. On a two-choice exam, try D alone and A plus D on the four-column sheet. These can appear blank and A respectively. Inspect all printed columns and flag out-of-range marks for review.
3. **Changing a key can mix scoring rules within one exam.** [The repository](../mobile/lib/data/repository.dart#L157) replaces the key while retaining earlier answer snapshots. Grade identical responses before and after a key edit. Require a new version or an explicit audited regrade so teachers can tell which key produced each score.

## Verification on Windows

- Flutter tests recorded 23 passes and 7 failures. One scan assertion assumes Unix path separators, one widget test imports a missing package, and five failures involve Pi connectivity or mode display. The scan tests use saved OMR readings, so they cannot establish camera accuracy.
- Backend pytest recorded 44 passes, 1 failure and 4 skips. The failed check invoked an unavailable python3 command. Running export_template.py --check with the virtual environment interpreter confirmed the Java template is current. The Java/OpenCV parity tests skipped because their prerequisites were unavailable.
- ADB listed no connected device. The grading risks above come from code inspection. Physical scans and the proposed reproduction cases remain unverified.

## Proposed acceptance tests

1. **Physical pilot.** Print at actual size, fill by hand and photograph on target Android phones in airplane mode. Include erasures, faint marks, shadows, skew, conflicting IDs and duplicate scans. Compare with independently marked ground truth. Record wrong automatic decisions, review rate, failed scans, identity errors and score discrepancies. Require zero silent identity errors in the pilot and agree on score tolerances before evaluation.
2. **Paper generation.** Save a versioned exam containing prompts, choices, marks, answer key and rubrics. Export a student PDF and separate teacher key from that version. Start with the existing answer sheet as a separate page. Print, complete and rescan a mixed exam. Verify numbering, page identity, available marks and absence of solutions on student pages.
3. **Written responses.** Begin with bounded short answers in fixed response boxes. Link each crop to exam version, page, student and question. Evaluate handwriting transcription separately from rubric-based scoring. Use permissioned samples with teacher marks and hold out entire students. Compare exact score agreement, mean absolute mark error and review rate by question. Show the original crop, transcript, suggested points and rubric to the teacher for approval. Keep illegible or missing responses pending. Verify offline operation on the target phone before expanding to longer answers.
