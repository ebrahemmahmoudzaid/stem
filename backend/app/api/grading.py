from typing import List, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..database import get_db
from ..hardware.websocket_manager import manager
from ..models import Exam, Student, StudentAnswer, Submission
from ..schemas import AnswerOverride, SubmissionOut
from ..services import grading_service, image_service, report_service
from ..services.omr_service import OMREngine, OMRError, get_default_engine

router = APIRouter(prefix="/api/grading", tags=["grading"])


@router.post("/scan", response_model=SubmissionOut, status_code=201)
async def scan_sheet(
    image: UploadFile = File(..., description="Photo of the SmartGrade bubble sheet"),
    exam_id: Optional[int] = Form(None, description="Exam id; if omitted, read from sheet Exam ID bubbles"),
    student_id: Optional[int] = Form(None, description="Student DB id"),
    student_code: Optional[str] = Form(None, description="Student code; if omitted, read from sheet"),
    db: Session = Depends(get_db),
):
    raw = await image.read()
    try:
        data = await run_in_threadpool(image_service.normalize_image_bytes, raw)
    except image_service.ImageError as exc:
        raise HTTPException(400, str(exc))

    engine: OMREngine = get_default_engine()
    # Read header first if needed to resolve exam
    exam = db.get(Exam, exam_id) if exam_id else None
    if exam_id and not exam:
        raise HTTPException(404, f"Exam {exam_id} not found")
    try:
        if exam is None:
            omr_full = await run_in_threadpool(engine.process_bytes, data)
            if not omr_full.exam_id.value:
                raise HTTPException(422, "No exam selected and Exam ID bubbles could not be read")
            exam = db.get(Exam, int(omr_full.exam_id.value))
            if not exam:
                raise HTTPException(404, f"Exam ID {omr_full.exam_id.value} read from sheet does not exist")
        omr = await run_in_threadpool(engine.process_bytes, data,
                                      num_questions=exam.total_questions, choices_count=exam.choices_count)
    except OMRError as exc:
        raise HTTPException(422, f"Sheet processing failed: {exc}")

    key = {k.question_number: k.correct_answer for k in exam.answer_keys}
    if len(key) < exam.total_questions:
        raise HTTPException(409, f"Exam '{exam.title}' has no complete answer key yet")

    student = None
    if student_id:
        student = db.get(Student, student_id)
    elif student_code:
        student = db.scalar(select(Student).where(Student.student_code == student_code.strip()))
    elif omr.student_id.value:
        code = omr.student_id.value
        student = db.scalar(select(Student).where(Student.student_code == code))
        if not student:
            raise HTTPException(404, f"Student ID '{code}' read from the sheet is not registered")
    if not student:
        raise HTTPException(422 if not (student_id or student_code) else 404,
                            "Student not found / not selected (and Student ID bubbles unreadable)")

    result = grading_service.grade(grading_service.from_omr(omr), key, exam.total_questions)
    warnings = list(omr.warnings)
    if omr.student_id.value and omr.student_id.value != student.student_code:
        warnings.append(f"Sheet Student ID {omr.student_id.value} differs from selected student {student.student_code}")
    if omr.exam_id.value and int(omr.exam_id.value) != exam.id:
        warnings.append(f"Sheet Exam ID {omr.exam_id.value} differs from selected exam {exam.id}")

    path = image_service.save_upload(data, prefix=f"e{exam.id}_s{student.id}")
    sub = Submission(student_id=student.id, exam_id=exam.id, image_path=path,
                     total_questions=result.total_questions, correct_count=result.correct,
                     wrong_count=result.wrong, unanswered_count=result.unanswered,
                     review_count=result.needs_review, percentage=result.percentage,
                     warnings="\n".join(warnings))
    sub.answers = [StudentAnswer(question_number=d.question_number, selected_answer=d.selected_answer,
                                 correct_answer=d.correct_answer, status=d.status, confidence=d.confidence)
                   for d in result.details]
    db.add(sub)
    db.commit()
    db.refresh(sub)
    out = report_service.submission_detail(sub)
    await manager.broadcast_to_clients({"event": "SCAN_COMPLETED", "submission_id": sub.id,
                                        "student_name": student.full_name, "percentage": sub.percentage})
    return out


def _get(db: Session, rid: int) -> Submission:
    s = db.get(Submission, rid)
    if not s:
        raise HTTPException(404, "Result not found")
    return s


@router.get("/results", response_model=List[SubmissionOut])
def list_results(exam_id: Optional[int] = Query(None), student_id: Optional[int] = Query(None),
                 db: Session = Depends(get_db)):
    q = select(Submission).order_by(Submission.created_at.desc())
    if exam_id:
        q = q.where(Submission.exam_id == exam_id)
    if student_id:
        q = q.where(Submission.student_id == student_id)
    return [report_service.submission_summary(s) for s in db.scalars(q).all()]


@router.get("/results/{rid}", response_model=SubmissionOut)
def get_result(rid: int, db: Session = Depends(get_db)):
    return report_service.submission_detail(_get(db, rid))


@router.get("/results/{rid}/report.pdf")
def get_report_pdf(rid: int, db: Session = Depends(get_db)):
    pdf = report_service.submission_pdf(_get(db, rid))
    return Response(pdf, media_type="application/pdf",
                    headers={"Content-Disposition": f'attachment; filename="smartgrade_result_{rid}.pdf"'})


@router.patch("/results/{rid}/answers/{question_number}", response_model=SubmissionOut)
async def override_answer(rid: int, question_number: int, body: AnswerOverride, db: Session = Depends(get_db)):
    """Teacher review: set what the student actually marked for one question
    (typically a Needs Review one). Status and the submission's score are
    recomputed; the row is flagged manually_reviewed."""
    sub = _get(db, rid)
    ans = next((a for a in sub.answers if a.question_number == question_number), None)
    if ans is None:
        raise HTTPException(404, f"Question {question_number} not in this result")
    if body.selected_answer and body.selected_answer not in "ABCD"[: sub.exam.choices_count]:
        raise HTTPException(422, f"Exam only has choices A-{'ABCD'[sub.exam.choices_count - 1]}")
    ans.selected_answer = body.selected_answer
    ans.status = grading_service.status_for(body.selected_answer, ans.correct_answer)
    ans.confidence = 1.0
    ans.manually_reviewed = True
    for k, v in grading_service.recount([a.status for a in sub.answers], sub.total_questions).items():
        setattr(sub, k, v)
    db.commit()
    db.refresh(sub)
    await manager.broadcast_to_clients({"event": "RESULT_UPDATED", "submission_id": sub.id,
                                        "percentage": sub.percentage})
    return report_service.submission_detail(sub)


@router.delete("/results/{rid}", status_code=204)
def delete_result(rid: int, db: Session = Depends(get_db)):
    db.delete(_get(db, rid))
    db.commit()
