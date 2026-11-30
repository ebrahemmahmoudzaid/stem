"""Run the Android OMR engine (Java, on a desktop JVM with OpenCV) on the
sample answer sheets and save its raw output as JSON fixtures for the Flutter
tests (mobile/test/fixtures/omr/). These are REAL engine outputs, so the
Dart tests exercise Java OMR -> Dart grading -> SQLite with real data.

    python scripts/make_mobile_omr_fixtures.py   (needs javac + OpenCV jar, see
                                                  backend/tests/test_android_omr_parity.py)
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(ROOT, "backend", "tests"), os.path.join(ROOT, "backend"), os.path.join(ROOT, "scripts")]
from test_android_omr_parity import HARNESS, JAVA_SRC, _jar  # noqa: E402

OUT = os.path.join(ROOT, "mobile", "test", "fixtures", "omr")


def main():
    jar = _jar()
    if not jar or not shutil.which("javac"):
        sys.exit("javac / OpenCV jar not found")
    meta = json.load(open(os.path.join(ROOT, "sample_data", "answer_keys", "sample_exam_answer_key.json")))
    sheets = os.path.join(ROOT, "sample_data", "answer_sheets")
    names = sorted(meta["expected_results"])
    with tempfile.TemporaryDirectory() as tmp:
        srcs = [os.path.join(JAVA_SRC, f) for f in os.listdir(JAVA_SRC) if f.endswith(".java")] + [HARNESS]
        subprocess.run(["javac", "-cp", jar, "-d", tmp] + srcs, check=True)
        p = subprocess.run(["java", "-cp", f"{jar}{os.pathsep}{tmp}", "OmrJvmCheck",
                            str(meta["exam"]["total_questions"]), "4"] + [os.path.join(sheets, n) for n in names],
                           check=True, capture_output=True, text=True)
    os.makedirs(OUT, exist_ok=True)
    rows = [json.loads(l) for l in p.stdout.splitlines() if l.startswith("{")]
    for name, row in zip(names, rows):
        assert row["ok"], row
        with open(os.path.join(OUT, name.replace(".jpg", ".json")), "w") as f:
            json.dump(row["result"], f, indent=1)
    with open(os.path.join(OUT, "_sample_exam.json"), "w") as f:
        json.dump({k: meta[k] for k in ("student", "exam", "answer_key", "expected_results")}, f, indent=1)
    print(f"Wrote {len(rows)} fixtures to {OUT}")


if __name__ == "__main__":
    main()
