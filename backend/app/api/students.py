from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import Student
from ..schemas import StudentCreate, StudentOut, StudentUpdate

router = APIRouter(prefix="/api/students", tags=["students"])


def _get(db: Session, sid: int) -> Student:
    s = db.get(Student, sid)
    if not s:
        raise HTTPException(404, "Student not found")
    return s


@router.get("", response_model=List[StudentOut])
def list_students(search: Optional[str] = Query(None, max_length=100), db: Session = Depends(get_db)):
    q = select(Student).order_by(Student.full_name)
    if search:
        like = f"%{search.strip()}%"
        q = q.where(or_(Student.full_name.ilike(like), Student.student_code.ilike(like)))
    return db.scalars(q).all()


@router.post("", response_model=StudentOut, status_code=201)
def create_student(body: StudentCreate, db: Session = Depends(get_db)):
    if db.scalar(select(Student).where(Student.student_code == body.student_code)):
        raise HTTPException(409, f"Student code '{body.student_code}' already exists")
    s = Student(**body.model_dump())
    db.add(s)
    db.commit()
    db.refresh(s)
    return s


@router.get("/{sid}", response_model=StudentOut)
def get_student(sid: int, db: Session = Depends(get_db)):
    return _get(db, sid)


@router.put("/{sid}", response_model=StudentOut)
def update_student(sid: int, body: StudentUpdate, db: Session = Depends(get_db)):
    s = _get(db, sid)
    data = body.model_dump(exclude_unset=True, exclude_none=True)
    if "student_code" in data and data["student_code"] != s.student_code:
        if db.scalar(select(Student).where(Student.student_code == data["student_code"])):
            raise HTTPException(409, "Student code already exists")
    for k, v in data.items():
        setattr(s, k, v.strip() if isinstance(v, str) else v)
    db.commit()
    db.refresh(s)
    return s


@router.delete("/{sid}", status_code=204)
def delete_student(sid: int, db: Session = Depends(get_db)):
    db.delete(_get(db, sid))
    db.commit()
