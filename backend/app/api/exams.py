from typing import List

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import AnswerKey, Exam
from ..schemas import AnswerKeyIn, AnswerKeyOut, ExamCreate, ExamOut, ExamUpdate
from ..services.sheet_template import CHOICES

router = APIRouter(prefix="/api/exams", tags=["exams"])


def _get(db: Session, eid: int) -> Exam:
    e = db.get(Exam, eid)
    if not e:
        raise HTTPException(404, "Exam not found")
    return e


def _out(e: Exam) -> ExamOut:
    o = ExamOut.model_validate(e)
    o.has_answer_key = len(e.answer_keys) >= e.total_questions
    return o


@router.get("", response_model=List[ExamOut])
def list_exams(db: Session = Depends(get_db)):
    return [_out(e) for e in db.scalars(select(Exam).order_by(Exam.created_at.desc())).all()]


@router.post("", response_model=ExamOut, status_code=201)
def create_exam(body: ExamCreate, db: Session = Depends(get_db)):
    e = Exam(**body.model_dump())
    db.add(e)
    db.commit()
    db.refresh(e)
    return _out(e)


@router.get("/{eid}", response_model=ExamOut)
def get_exam(eid: int, db: Session = Depends(get_db)):
    return _out(_get(db, eid))


@router.put("/{eid}", response_model=ExamOut)
def update_exam(eid: int, body: ExamUpdate, db: Session = Depends(get_db)):
    e = _get(db, eid)
    for k, v in body.model_dump(exclude_unset=True, exclude_none=True).items():
        setattr(e, k, v)
    # Drop key entries that no longer fit the exam configuration
    valid = set(CHOICES[: e.choices_count])
    for k in list(e.answer_keys):
        if k.question_number > e.total_questions or k.correct_answer not in valid:
            e.answer_keys.remove(k)
    db.commit()
    db.refresh(e)
    return _out(e)


@router.delete("/{eid}", status_code=204)
def delete_exam(eid: int, db: Session = Depends(get_db)):
    db.delete(_get(db, eid))
    db.commit()


@router.post("/{eid}/answer-key", response_model=AnswerKeyOut)
def set_answer_key(eid: int, body: AnswerKeyIn, db: Session = Depends(get_db)):
    e = _get(db, eid)
    answers = body.as_dict()
    valid = CHOICES[: e.choices_count]
    errors = []
    clean = {}
    for q, a in answers.items():
        q = int(q)
        a = (a or "").strip().upper()
        if not 1 <= q <= e.total_questions:
            errors.append(f"Question {q} outside 1..{e.total_questions}")
        elif a not in valid:
            errors.append(f"Question {q}: '{a}' not in {valid}")
        else:
            clean[q] = a
    missing = [q for q in range(1, e.total_questions + 1) if q not in clean]
    if missing and not errors:
        errors.append(f"Missing answers for questions: {missing[:20]}")
    if errors:
        raise HTTPException(422, {"errors": errors})
    db.execute(delete(AnswerKey).where(AnswerKey.exam_id == eid))
    db.add_all([AnswerKey(exam_id=eid, question_number=q, correct_answer=a) for q, a in sorted(clean.items())])
    db.commit()
    return AnswerKeyOut(exam_id=eid, total_questions=e.total_questions, answers=clean)


@router.get("/{eid}/answer-key", response_model=AnswerKeyOut)
def get_answer_key(eid: int, db: Session = Depends(get_db)):
    e = _get(db, eid)
    db.refresh(e)
    return AnswerKeyOut(exam_id=eid, total_questions=e.total_questions,
                        answers={k.question_number: k.correct_answer for k in e.answer_keys})
