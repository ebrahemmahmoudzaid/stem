"""Load the sample student, exam and answer key into a RUNNING backend.

    python scripts/seed_sample_data.py --url http://127.0.0.1:8000
    python scripts/seed_sample_data.py --scan   # also grade the sample sheets
"""
import argparse
import json
import os

import httpx

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8000")
    ap.add_argument("--scan", action="store_true")
    a = ap.parse_args()
    meta = json.load(open(os.path.join(ROOT, "sample_data", "answer_keys", "sample_exam_answer_key.json")))
    c = httpx.Client(base_url=a.url, timeout=60)
    students = c.get("/api/students", params={"search": meta["student"]["student_code"]}).json()
    student = next((s for s in students if s["student_code"] == meta["student"]["student_code"]), None)
    if not student:
        student = c.post("/api/students", json=meta["student"]).raise_for_status().json()
    exams = [e for e in c.get("/api/exams").json() if e["title"] == meta["exam"]["title"]]
    exam = exams[0] if exams else c.post("/api/exams", json=meta["exam"]).raise_for_status().json()
    c.post(f"/api/exams/{exam['id']}/answer-key", json={"answers": meta["answer_key"]}).raise_for_status()
    print(f"Student id={student['id']} code={student['student_code']}; exam id={exam['id']} (key saved)")
    if exam["id"] != int(meta["exam_id_on_sheet"]):
        print(f"NOTE: sample sheets carry Exam ID {meta['exam_id_on_sheet']}; this exam has id {exam['id']}. "
              "Scans with an explicit exam selection still work (a warning is stored).")
    if a.scan:
        d = os.path.join(ROOT, "sample_data", "answer_sheets")
        for name in sorted(os.listdir(d)):
            with open(os.path.join(d, name), "rb") as f:
                r = c.post("/api/grading/scan", data={"exam_id": exam["id"], "student_id": student["id"]},
                           files={"image": (name, f, "image/jpeg")})
            j = r.json()
            print(name, r.status_code, j.get("score"), j.get("percentage"), j.get("detail", ""))


if __name__ == "__main__":
    main()
