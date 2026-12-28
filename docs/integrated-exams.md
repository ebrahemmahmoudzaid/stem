# SmartGrade Classroom Workflow & Remote AI Deployment

## Classroom workflow (English-only)

1. **Build the offline roster:** Add students under **Students** (name and unique student ID). All student records and performance history stay in SQLite on the phone.
2. **Create a multi-page exam:** Open **Exams → Create exam**, enter an English title and STEM subject, and add MCQ (`Choice`) and/or written/essay questions (`Short answer`, `Numerical`, `Essay`, `Mathematical working`, with up to 3 extra continuation pages per essay). Optionally use **Draft question** or **Draft answer & rubric** when Remote AI is connected.
3. **Publish & export per-student PDFs:** Select the students and publish. Open the exam to export using any of the three modes:
   - **Individual student PDF** (`Print` or `Share` `<student_code>_<name>_<exam>.pdf`)
   - **Combined class PDF** (`Class PDF` or `Share class PDF`)
   - **Batch export** (`Export all student PDFs` — writes every student's individual PDF to disk and creates a shareable `.zip` bundle)
   - Print on A4, single-sided, at 100% scale. Verify the four black corner squares and the top-right student QR code (containing student name, ID, exam ID, page index, and token).
4. **Scan pages in any order:** Open **Scan** (or **Exams → Import page**) and frame all four corner squares and the QR code. Original full-page photos are preserved locally. Unknown, tampered, or duplicate pages are rejected automatically.
   - If the optional Raspberry Pi accessory is connected, `PAPER_DETECTED` can trigger auto-capture and the LED can be controlled directly from the Scan screen.
5. **Offline MCQ grading & MCQ-only review:** Clear MCQ marks and blanks grade immediately offline. **Double or ambiguous MCQ marks score `0` and appear in MCQ Review** (and on the student's result page) so the teacher can resolve the physical bubble mark.
6. **AI-only Essay grading:** Once all pages for a student are scanned, written/essay crops upload in page order to the configured remote AI API (`backend/app/remote_ai.py`). **Only the AI response is stored as the final essay score** — no teacher review values or overrides are stored for essays.
7. **Track student history & performance:** Tap any student on the **Students** tab (or tap **History** on the post-scan confirmation banner) to view overall average, offline MCQ vs. AI Essay performance, subject breakdown, and chronological exam history.

## Remote AI deployment

Deploy the stateless FastAPI app (`backend/app/remote_ai.py`) behind HTTPS on a trusted host using any multimodal Chat Completions provider that accepts JPEG data URLs and JSON object output.

| Server environment variable | Value |
|---|---|
| `SMARTGRADE_AI_URL` | Full HTTPS provider endpoint for chat completions |
| `SMARTGRADE_AI_KEY` | Provider secret kept on the server |
| `SMARTGRADE_MODEL` | Provider model ID (preferably pinned) |
| `SMARTGRADE_TOKEN` | Random, high-entropy access token for this deployment |

Install `backend/requirements.txt` and run behind an HTTPS reverse proxy:

```sh
cd backend
python -m uvicorn app.remote_ai:app --host 127.0.0.1 --port 8010 --no-access-log
```

On Android, open **Settings → Remote AI API** (or the cloud icon on **Exams**), enter the HTTPS URL and access token, and tap **Save & sync**. Credentials are stored in Android secure storage; updating the URL preserves the already-saved token when the token field is left blank.

The phone sends only the question text, model answer, rubric, and cropped writing areas (never printed roster fields or QR tokens). Confirm provider retention policies before submitting real student work.
