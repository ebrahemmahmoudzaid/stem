"""Pydantic request/response schemas."""
from datetime import datetime
from typing import Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

from ..services.sheet_template import CHOICES, MAX_CHOICES, MAX_QUESTIONS


class StudentBase(BaseModel):
    student_code: str = Field(..., min_length=1, max_length=32, pattern=r"^[A-Za-z0-9_-]+$")
    full_name: str = Field(..., min_length=1, max_length=120)

    @field_validator("full_name", "student_code")
    @classmethod
    def strip(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("must not be blank")
        return v


class StudentCreate(StudentBase):
    pass


class StudentUpdate(BaseModel):
    student_code: Optional[str] = Field(None, min_length=1, max_length=32, pattern=r"^[A-Za-z0-9_-]+$")
    full_name: Optional[str] = Field(None, min_length=1, max_length=120)


class StudentOut(StudentBase):
    model_config = ConfigDict(from_attributes=True)
    id: int
    created_at: datetime


class ExamBase(BaseModel):
    title: str = Field(..., min_length=1, max_length=200)
    subject: str = Field("", max_length=120)
    description: str = Field("", max_length=2000)
    total_questions: int = Field(..., ge=1, le=MAX_QUESTIONS)
    choices_count: int = Field(4, ge=2, le=MAX_CHOICES)


class ExamCreate(ExamBase):
    pass


class ExamUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=1, max_length=200)
    subject: Optional[str] = Field(None, max_length=120)
    description: Optional[str] = Field(None, max_length=2000)
    total_questions: Optional[int] = Field(None, ge=1, le=MAX_QUESTIONS)
    choices_count: Optional[int] = Field(None, ge=2, le=MAX_CHOICES)


class ExamOut(ExamBase):
    model_config = ConfigDict(from_attributes=True)
    id: int
    created_at: datetime
    has_answer_key: bool = False


class AnswerKeyIn(BaseModel):
    """Either a dict {"1": "A", ...} or a list ["A", "C", ...] (index 0 = Q1)."""
    answers: Dict[int, str] | List[str]

    def as_dict(self) -> Dict[int, str]:
        if isinstance(self.answers, list):
            return {i + 1: a for i, a in enumerate(self.answers)}
        return dict(self.answers)


class AnswerKeyOut(BaseModel):
    exam_id: int
    total_questions: int
    answers: Dict[int, str]


class AnswerDetail(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    question_number: int
    selected_answer: Optional[str]
    correct_answer: Optional[str]
    status: str
    confidence: float
    manually_reviewed: bool = False


class AnswerOverride(BaseModel):
    """Teacher's decision for one question after looking at the paper.
    selected_answer = the choice the student really marked, or null for blank."""
    selected_answer: Optional[str] = Field(None, max_length=1)

    @field_validator("selected_answer")
    @classmethod
    def upper(cls, v):
        if v is None or v.strip() == "":
            return None
        v = v.strip().upper()
        if v not in CHOICES:
            raise ValueError(f"must be one of {CHOICES} or null")
        return v


class SubmissionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    student_id: int
    exam_id: int
    student_code: str
    student_name: str
    exam_title: str
    choices_count: int = 4
    total_questions: int
    correct_count: int
    wrong_count: int
    unanswered_count: int
    review_count: int
    percentage: float
    score: str
    warnings: List[str] = []
    created_at: datetime
    answers: List[AnswerDetail] = []


class DashboardStats(BaseModel):
    total_students: int
    total_exams: int
    total_submissions: int
    average_score: float


VALID_CHOICES = CHOICES
