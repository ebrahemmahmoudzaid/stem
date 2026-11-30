"""Grading engine – independent of OMR.

Input : extracted answers (from OMR or any other source), answer key, total
        question count.
Output: counts, percentage and per-question detail.

Rules
-----
* correct       : exactly one confident mark equal to the key
* wrong         : exactly one confident mark different from the key
* unanswered    : no mark
* needs_review  : multiple marks, partial marks or low confidence – never
                  counted as correct (a teacher can re-grade it manually)
Percentage = correct / total_questions * 100
"""
from __future__ import annotations

from dataclasses import dataclass, field, asdict
from typing import Dict, List, Optional

LOW_CONFIDENCE = 0.55


@dataclass
class ExtractedAnswer:
    question_number: int
    selected: Optional[str]
    status: str = "answered"   # answered | blank | multiple | needs_review
    confidence: float = 1.0
    marked: List[str] = field(default_factory=list)


@dataclass
class QuestionResult:
    question_number: int
    selected_answer: Optional[str]
    correct_answer: Optional[str]
    status: str
    confidence: float


@dataclass
class GradeResult:
    total_questions: int
    correct: int
    wrong: int
    unanswered: int
    needs_review: int
    percentage: float
    details: List[QuestionResult]

    @property
    def score(self) -> str:
        return f"{self.correct}/{self.total_questions}"

    def to_dict(self):
        d = asdict(self)
        d["score"] = self.score
        return d


def grade(extracted: List[ExtractedAnswer], answer_key: Dict[int, str],
          total_questions: int, low_confidence: float = LOW_CONFIDENCE) -> GradeResult:
    if total_questions < 1:
        raise ValueError("total_questions must be >= 1")
    by_q = {e.question_number: e for e in extracted}
    details: List[QuestionResult] = []
    c = w = u = r = 0
    for q in range(1, total_questions + 1):
        key = answer_key.get(q)
        e = by_q.get(q)
        if e is None or e.status == "blank" or (e.status == "answered" and not e.selected):
            status, sel, conf = "unanswered", None, (e.confidence if e else 0.0)
            u += 1
        elif e.status in ("multiple", "needs_review") or e.confidence < low_confidence:
            status = "needs_review"
            sel = "/".join(e.marked) if e.marked else e.selected
            conf = e.confidence
            r += 1
        elif key is None:
            status, sel, conf = "needs_review", e.selected, e.confidence  # no key for question
            r += 1
        elif e.selected == key:
            status, sel, conf = "correct", e.selected, e.confidence
            c += 1
        else:
            status, sel, conf = "wrong", e.selected, e.confidence
            w += 1
        details.append(QuestionResult(q, sel, key, status, round(float(conf), 3)))
    pct = round(c / total_questions * 100.0, 2)
    return GradeResult(total_questions, c, w, u, r, pct, details)


def from_omr(omr_result) -> List[ExtractedAnswer]:
    return [ExtractedAnswer(q.question_number, q.selected, q.status, q.confidence, list(q.marked))
            for q in omr_result.questions]


def status_for(selected, correct) -> str:
    """Status of a question whose answer is known for certain (e.g. after a
    teacher's manual review)."""
    if not selected:
        return "unanswered"
    return "correct" if selected == correct else "wrong"


def recount(statuses: List[str], total_questions: int) -> dict:
    c = statuses.count("correct")
    return {"correct_count": c, "wrong_count": statuses.count("wrong"),
            "unanswered_count": statuses.count("unanswered"),
            "review_count": statuses.count("needs_review"),
            "percentage": round(c / total_questions * 100.0, 2) if total_questions else 0.0}
