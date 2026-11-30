"""Student CRUD, exams, answer keys, scanning and persistence via the REST API."""
import os


def test_health(client):
    r = client.get("/api/health")
    assert r.status_code == 200 and r.json()["status"] == "ok"


def test_student_crud(client):
    r = client.post("/api/students", json={"student_code": "S100", "full_name": "  Omar Ali "})
    assert r.status_code == 201
    s = r.json()
    assert s["full_name"] == "Omar Ali"
    assert client.post("/api/students", json={"student_code": "S100", "full_name": "Dup"}).status_code == 409
    assert client.post("/api/students", json={"student_code": "bad code!", "full_name": "x"}).status_code == 422
    assert client.get(f"/api/students/{s['id']}").json()["student_code"] == "S100"
    r = client.put(f"/api/students/{s['id']}", json={"full_name": "Omar A. Ali"})
    assert r.status_code == 200 and r.json()["full_name"] == "Omar A. Ali"
    assert any(x["id"] == s["id"] for x in client.get("/api/students", params={"search": "omar"}).json())
    assert client.delete(f"/api/students/{s['id']}").status_code == 204
    assert client.get(f"/api/students/{s['id']}").status_code == 404


def test_exam_validation_and_answer_key(client):
    assert client.post("/api/exams", json={"title": "Too many", "total_questions": 101}).status_code == 422
    assert client.post("/api/exams", json={"title": "Zero", "total_questions": 0}).status_code == 422
    assert client.post("/api/exams", json={"title": "5 choices", "total_questions": 5, "choices_count": 5}).status_code == 422
    r = client.post("/api/exams", json={"title": "Quiz", "subject": "Sci", "total_questions": 4, "choices_count": 3})
    assert r.status_code == 201
    e = r.json()
    assert e["has_answer_key"] is False
    # D is invalid with 3 choices; missing question; out-of-range question
    assert client.post(f"/api/exams/{e['id']}/answer-key", json={"answers": ["A", "B", "C", "D"]}).status_code == 422
    assert client.post(f"/api/exams/{e['id']}/answer-key", json={"answers": {"1": "A", "2": "B"}}).status_code == 422
    assert client.post(f"/api/exams/{e['id']}/answer-key", json={"answers": {"1": "A", "2": "B", "3": "C", "4": "A", "9": "A"}}).status_code == 422
    r = client.post(f"/api/exams/{e['id']}/answer-key", json={"answers": {"1": "a", "2": "B", "3": "C", "4": "A"}})
    assert r.status_code == 200
    assert client.get(f"/api/exams/{e['id']}/answer-key").json()["answers"] == {"1": "A", "2": "B", "3": "C", "4": "A"}
    assert client.get(f"/api/exams/{e['id']}").json()["has_answer_key"] is True
    # shrinking the exam trims the key
    client.put(f"/api/exams/{e['id']}", json={"total_questions": 2})
    assert client.get(f"/api/exams/{e['id']}/answer-key").json()["answers"] == {"1": "A", "2": "B"}
    assert client.delete(f"/api/exams/{e['id']}").status_code == 204


def _setup_sample(client, meta):
    st = client.post("/api/students", json=meta["student"])
    student = st.json() if st.status_code == 201 else next(
        s for s in client.get("/api/students").json() if s["student_code"] == meta["student"]["student_code"])
    exam = client.post("/api/exams", json=meta["exam"]).json()
    assert client.post(f"/api/exams/{exam['id']}/answer-key", json={"answers": meta["answer_key"]}).status_code == 200
    return student, exam


def test_scan_end_to_end_and_persistence(client, sample_meta, sheets_dir):
    student, exam = _setup_sample(client, sample_meta)
    results = {}
    for name, exp in sample_meta["expected_results"].items():
        with open(os.path.join(sheets_dir, name), "rb") as f:
            r = client.post("/api/grading/scan", data={"exam_id": str(exam["id"]), "student_id": str(student["id"])},
                            files={"image": (name, f, "image/jpeg")})
        assert r.status_code == 201, r.text
        j = r.json()
        assert (j["correct_count"], j["wrong_count"], j["unanswered_count"], j["review_count"]) == \
               (exp["correct"], exp["wrong"], exp["unanswered"], exp["needs_review"]), name
        assert j["percentage"] == exp["percentage"]
        assert len(j["answers"]) == 20
        results[name] = j["id"]
    # persisted and retrievable
    listed = client.get("/api/grading/results", params={"exam_id": exam["id"]}).json()
    assert {r["id"] for r in listed} >= set(results.values())
    detail = client.get(f"/api/grading/results/{results['sheet_03_multi_partial.jpg']}").json()
    by_q = {a["question_number"]: a for a in detail["answers"]}
    assert by_q[2]["status"] == "needs_review" and by_q[2]["selected_answer"] == "A/C"
    assert by_q[5]["status"] == "needs_review"
    assert by_q[14]["status"] == "unanswered" and by_q[14]["selected_answer"] is None
    pdf = client.get(f"/api/grading/results/{results['sheet_02_mixed_80.jpg']}/report.pdf")
    assert pdf.status_code == 200 and pdf.content[:4] == b"%PDF"
    stats = client.get("/api/dashboard/stats").json()
    assert stats["total_submissions"] >= 5 and stats["average_score"] > 0


def test_scan_reads_ids_from_sheet(client, sample_meta, sheets_dir):
    """With no student selected, the Student ID bubbles identify the student."""
    exams = [e for e in client.get("/api/exams").json() if e["title"] == sample_meta["exam"]["title"]]
    with open(os.path.join(sheets_dir, "sheet_01_perfect.jpg"), "rb") as f:
        r = client.post("/api/grading/scan", data={"exam_id": str(exams[0]["id"])},
                        files={"image": ("s.jpg", f, "image/jpeg")})
    assert r.status_code == 201, r.text
    assert r.json()["student_code"] == sample_meta["student"]["student_code"]


def test_scan_errors(client, sample_meta):
    exams = client.get("/api/exams").json()
    r = client.post("/api/grading/scan", data={"exam_id": str(exams[0]["id"]), "student_id": "1"},
                    files={"image": ("x.jpg", b"not an image", "image/jpeg")})
    assert r.status_code == 400
    import numpy as np, cv2
    blank = cv2.imencode(".jpg", np.full((800, 600, 3), 255, np.uint8))[1].tobytes()
    r = client.post("/api/grading/scan", data={"exam_id": str(exams[0]["id"]), "student_id": "1"},
                    files={"image": ("b.jpg", blank, "image/jpeg")})
    assert r.status_code == 422 and "marker" in r.json()["detail"].lower()
    r = client.post("/api/grading/scan", data={"exam_id": "9999"}, files={"image": ("b.jpg", blank, "image/jpeg")})
    assert r.status_code == 404


def test_database_persistence_across_sessions(client):
    """Data written via the API is visible from a brand-new DB session."""
    from app.database import SessionLocal
    from app.models import Student, Submission
    client.post("/api/students", json={"student_code": "PERSIST1", "full_name": "Persist Me"})
    with SessionLocal() as db:
        assert db.query(Student).filter_by(student_code="PERSIST1").one().full_name == "Persist Me"
        sub = db.query(Submission).first()
        assert sub is not None and len(sub.answers) == sub.total_questions


def test_teacher_review_override(client, sample_meta, sheets_dir):
    """Needs-review questions can be resolved by the teacher; score is recomputed."""
    exams = [e for e in client.get("/api/exams").json() if e["title"] == sample_meta["exam"]["title"]]
    students = client.get("/api/students", params={"search": "202401"}).json()
    with open(os.path.join(sheets_dir, "sheet_03_multi_partial.jpg"), "rb") as f:
        r = client.post("/api/grading/scan", data={"exam_id": str(exams[0]["id"]), "student_id": str(students[0]["id"])},
                        files={"image": ("s.jpg", f, "image/jpeg")})
    sub = r.json()
    assert (sub["correct_count"], sub["review_count"], sub["percentage"]) == (15, 3, 75.0)
    assert sub["choices_count"] == 4
    key = sample_meta["answer_key"]
    # Q2 had A and C marked; teacher decides the intended answer was the correct one
    r = client.patch(f"/api/grading/results/{sub['id']}/answers/2", json={"selected_answer": key[1].lower()})
    assert r.status_code == 200
    j = r.json()
    q2 = next(a for a in j["answers"] if a["question_number"] == 2)
    assert q2["status"] == "correct" and q2["manually_reviewed"] is True and q2["confidence"] == 1.0
    assert (j["correct_count"], j["review_count"], j["percentage"]) == (16, 2, 80.0)
    # Q9 -> wrong choice, Q5 -> teacher says blank
    wrong = "ABCD"[("ABCD".index(key[8]) + 1) % 4]
    client.patch(f"/api/grading/results/{sub['id']}/answers/9", json={"selected_answer": wrong})
    j = client.patch(f"/api/grading/results/{sub['id']}/answers/5", json={"selected_answer": None}).json()
    assert (j["correct_count"], j["wrong_count"], j["unanswered_count"], j["review_count"]) == (16, 1, 3, 0)
    # persisted
    again = client.get(f"/api/grading/results/{sub['id']}").json()
    assert again["percentage"] == 80.0 and again["review_count"] == 0
    # validation
    assert client.patch(f"/api/grading/results/{sub['id']}/answers/2", json={"selected_answer": "E"}).status_code == 422
    assert client.patch(f"/api/grading/results/{sub['id']}/answers/99", json={"selected_answer": "A"}).status_code == 404
    assert client.patch(f"/api/grading/results/999999/answers/1", json={"selected_answer": "A"}).status_code == 404


def test_migration_adds_column_to_old_database(tmp_path):
    """A v1.0 database without manually_reviewed is upgraded in place."""
    import sqlite3
    from sqlalchemy import create_engine, inspect
    import app.database as dbm
    path = tmp_path / "old.db"
    con = sqlite3.connect(path)
    con.execute("CREATE TABLE student_answers (id INTEGER PRIMARY KEY, submission_id INTEGER, question_number INTEGER,"
                " selected_answer VARCHAR, correct_answer VARCHAR, status VARCHAR, confidence FLOAT)")
    con.execute("INSERT INTO student_answers VALUES (1, 1, 1, 'A', 'A', 'correct', 1.0)")
    con.commit(); con.close()
    old_engine = dbm.engine
    dbm.engine = create_engine(f"sqlite:///{path}")
    try:
        dbm._migrate()
        cols = {c["name"] for c in inspect(dbm.engine).get_columns("student_answers")}
        assert "manually_reviewed" in cols
        dbm._migrate()  # idempotent
    finally:
        dbm.engine.dispose()
        dbm.engine = old_engine
