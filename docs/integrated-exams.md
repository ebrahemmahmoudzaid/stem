# SmartGrade integrated exams

## Classroom workflow

1. Add students under **Students**. On the dashboard choose **Integrated exams**. The original Exams, Scan Sheet and Scan History tabs still serve the older fixed bubble sheets. Integrated results live inside each published paper.
2. Select **Create exam**, enter a title, choose a high school STEM subject and add questions. Enter English text or a topic for **Draft question**. For a written question, **Draft answer & rubric** keeps the prompt. Inspect the answer and every criterion. Each rubric line starts with a positive whole number of marks followed by a space and the criterion. Use the question menu to save a reusable copy to the subject bank.
3. Choose students and publish. This freezes the questions, layout, key and rubric. Unpublished edits are in memory. Publish a new exam for a changed key. The same Android installation that issued the paper must scan it.
4. Open the published exam. Print the class or one personalized copy on A4, single sided, at actual size. The teacher key prints separately. Check all four corner squares, math symbols, QR codes and page breaks before distributing. Equations are plain text. Use up to three continuation pages for an essay or worked solution.
5. Choose **Scan page** or **Import** and include all four squares. Capture one page at a time in any order. Keep any name or code outside the writing area. The scanner rejects missing or unknown identifiers and duplicate pages. Retake failed scans. Accepted pages are immutable. If a valid page needs a correction, open its question in results.
6. Bubble results appear locally. Missing pages keep totals pending. Once all pages for a student arrive, written answers enter remote grading. The phone retries on app launch, after capture, on manual sync and every minute while running. The operating system may suspend work in the background. Use the sync icon after restoring connectivity.
7. Expand a student to inspect each crop, transcript, criterion scores, flags and correction history. Difficult handwriting receives an estimated mark included in the automatic total. Failed service calls stay pending. Ambiguous multiple-choice marks are flagged and receive zero until corrected. Teacher corrections leave the original result intact.

[Example PDF](../sample_data/integrated_example.pdf) uses synthetic identifiers for the automated scanner check. A real device must generate its own copies to match the local roster.

## Remote AI deployment

Deploy the standalone FastAPI app from the backend directory on a trusted remote host. The original FastAPI grading server does not serve these routes. Use a provider that accepts multimodal Chat Completions requests with JPEG data URLs and JSON object output. Choose a model capable of reading handwriting and math. This repository includes no provider account or trained classroom weights.

| Server environment variable | Value |
|---|---|
| SMARTGRADE_AI_URL | Full HTTPS provider endpoint for chat completions |
| SMARTGRADE_AI_KEY | Provider secret kept on the server |
| SMARTGRADE_MODEL | Provider model ID, preferably a pinned version |
| SMARTGRADE_TOKEN | Random, high-entropy access token for this deployment |

Install backend/requirements.txt and run the following behind an HTTPS reverse proxy on that host.

```sh
python -m uvicorn app.remote_ai:app --host 127.0.0.1 --port 8010 --no-access-log
```

On Android, open **Integrated exams → cloud icon**, enter the service base URL and teacher token, and select **Connect**. The app stores the settings in secure storage. Connecting can submit pending responses. Confirm the destination before saving. Keep the provider key off the phone. The current service uses one shared token per deployment. For wider rollout, provision per-school access, rate limits, payload limits, revocation and monitoring without request bodies.

The phone sends the question, reference answer, rubric and cropped writing areas. Printed roster fields and QR tokens are excluded. Handwritten names or other identifiers inside a crop may still be visible. The remote app forwards content to the configured provider and does not write submissions to a database. Confirm provider retention settings, school authorization, local device protection and deletion schedules before using real student work. Deleting a student cascades to their copies, response images and grades. Preserve approved records first.

## Verification and release

- Run Flutter tests and analysis in mobile. Run pytest in backend with its requirements installed.
- To exercise the Java reader, install PyMuPDF in the test environment and set SMARTGRADE_OPENCV_JAR to an OpenPnP OpenCV jar with desktop natives. Set SG_SAMPLE to an absolute temporary PDF path. Run `flutter test test/papers_test.dart` in mobile, then `python scripts/check_paper.py` from the repository root with a JDK on PATH. The test generates a synthetic page, warps and rotates it, and checks the Java reader against known marks.
- On actual Android devices, print several complete personalized exams. Include faded fills, erasures, shadows, skew, interrupted uploads, unknown QR codes, duplicate pages and two students with similar names. Verify no wrong assignments. Check crop boundaries, grades, teacher overrides and retry behavior on each device.
- Benchmark provider cost, latency and transcription quality on approved samples for every response type. Track results by subject and question type. Compare the original automatic totals with independent teacher scores on the same frozen rubric. Keep hard-to-read estimates in the sample. Incomplete automatic results for complete exam submissions count as failures.

Prepare a CSV with one row per held-out exam. Use pseudonymous submission codes and raw marks. Leave automatic blank for an unavailable result.

```csv
submission,subject,maximum,teacher,automatic
trial-01,Physics,50,40,41.5
trial-02,Chemistry,40,34,
```

Run `python scripts/evaluate_grades.py validation.csv`. The numeric gate requires at least 98% of exams within three percentage points, inclusive, without rounding first. Passing a small synthetic sample cannot establish classroom readiness. Separately report severe errors and wrong student assignments.

## Progressive fine-tuning

Retain the pretrained provider model as the baseline. Only use explicitly approved examples with independently verified transcripts and criterion labels. Remove identifiers and review crops before export. Split by student and exam version so neither crosses training and evaluation. Train an eligible provider model on the approved training set, compare both versions on the same held-out exams, and record costs, latency, flags and subject-level errors. Promote a candidate by updating SMARTGRADE_MODEL only after checking regressions. Restore the previous model ID to roll back. No live training, dataset upload or automatic reuse of student work occurs in the app.
### Preparing approved labels

Keep sensitive data outside the repository. Run `python scripts/prepare_training.py manifest.jsonl new_private_directory` with the backend dependencies installed. Each line contains a reviewed example like this one. Crop paths are relative to the manifest. Remove identifiers and metadata before marking a record approved.

```json
{"approved":true,"split":"train","student_group":"anon-43","exam_group":"algebra-v2","images":["crop.jpg"],"question":{"kind":"Numerical","prompt":"Solve 2x = 4","marks":1,"answer":"2","rubric":[{"label":"Correct solution","points":1}]},"label":{"transcript":"x = 2","points":[1],"estimated":false,"explanation":"Correct solution"}}
```

Include a separate evaluation split with different student and exam groups. The tool rejects overlap across groups and identical image bytes, checks point limits, and creates local train.jsonl and evaluation.jsonl without group IDs. It cannot detect hidden identifiers or verify consent. Files still contain handwriting. Only the training split belongs in a training job. Check provider support for multimodal fine-tuning before using the output.
