"""SmartGrade fixed bubble-sheet template.

SINGLE SOURCE OF TRUTH for sheet geometry. Both the PDF generator
(scripts/generate_bubble_sheet.py) and the OMR engine (omr_service.py)
import this module, so printed coordinates and read coordinates can never
drift apart.

All coordinates are in millimetres on an A4 portrait page (210 x 297 mm),
origin at the TOP-LEFT corner, y growing downward. `normalized()` helpers
convert to 0..1 page coordinates.

Layout
------
* 4 solid square reference markers in the page corners.
* Student ID: 6 digit columns, each with bubbles 0-9.
* Exam ID:    3 digit columns, each with bubbles 0-9.
* Answers:    100 questions in 4 columns x 25 rows, 4 choices (A-D).
  Exams with fewer questions simply use the first N questions; the
  physical template never changes.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Dict, List, Tuple

PAGE_W_MM = 210.0
PAGE_H_MM = 297.0

# --- Reference markers -----------------------------------------------------
MARKER_SIZE_MM = 10.0
MARKER_CENTERS_MM: Dict[str, Tuple[float, float]] = {
    "tl": (15.0, 15.0),
    "tr": (195.0, 15.0),
    "bl": (15.0, 282.0),
    "br": (195.0, 282.0),
}

# --- Bubbles ---------------------------------------------------------------
BUBBLE_RADIUS_MM = 2.1
CHOICES = ["A", "B", "C", "D"]
MAX_CHOICES = len(CHOICES)
MAX_QUESTIONS = 100

# Answer grid
Q_COLUMNS = 4
Q_ROWS = 25
Q_COL_X0_MM = [20.0, 64.0, 108.0, 152.0]   # x of the question-number label
Q_FIRST_BUBBLE_DX_MM = 10.0               # label -> first bubble centre
Q_BUBBLE_PITCH_MM = 7.0                   # distance between choice bubbles
Q_ROW_Y0_MM = 114.0                       # centre y of the first row
Q_ROW_PITCH_MM = 6.2                      # distance between rows

# ID grids (digits 0-9 stacked vertically)
ID_DIGIT_Y0_MM = 58.0
ID_DIGIT_PITCH_MM = 4.9
STUDENT_ID_DIGITS = 6
STUDENT_ID_X0_MM = 22.0
EXAM_ID_DIGITS = 3
EXAM_ID_X0_MM = 80.0
ID_COL_PITCH_MM = 7.0

# Rendering resolution of the rectified sheet used by the OMR engine.
RECTIFIED_PX_PER_MM = 5.0


@dataclass(frozen=True)
class Bubble:
    x_mm: float
    y_mm: float
    r_mm: float = BUBBLE_RADIUS_MM

    def px(self, scale: float = RECTIFIED_PX_PER_MM) -> Tuple[int, int, int]:
        return (int(round(self.x_mm * scale)), int(round(self.y_mm * scale)),
                int(round(self.r_mm * scale)))

    def normalized(self) -> Tuple[float, float]:
        return (self.x_mm / PAGE_W_MM, self.y_mm / PAGE_H_MM)


def question_label_pos(q: int) -> Tuple[float, float]:
    """Position (mm) of the printed question number for question q (1-based)."""
    if not 1 <= q <= MAX_QUESTIONS:
        raise ValueError(f"question must be 1..{MAX_QUESTIONS}")
    col, row = divmod(q - 1, Q_ROWS)
    return Q_COL_X0_MM[col], Q_ROW_Y0_MM + row * Q_ROW_PITCH_MM


def question_bubbles(q: int) -> List[Bubble]:
    """Bubble centres for question q (1-based), one per choice A-D."""
    x0, y = question_label_pos(q)
    return [Bubble(x0 + Q_FIRST_BUBBLE_DX_MM + i * Q_BUBBLE_PITCH_MM, y)
            for i in range(MAX_CHOICES)]


def id_bubbles(x0: float, digits: int) -> List[List[Bubble]]:
    """Returns [column][digit 0-9] bubbles."""
    return [[Bubble(x0 + c * ID_COL_PITCH_MM, ID_DIGIT_Y0_MM + d * ID_DIGIT_PITCH_MM)
             for d in range(10)] for c in range(digits)]


def student_id_bubbles() -> List[List[Bubble]]:
    return id_bubbles(STUDENT_ID_X0_MM, STUDENT_ID_DIGITS)


def exam_id_bubbles() -> List[List[Bubble]]:
    return id_bubbles(EXAM_ID_X0_MM, EXAM_ID_DIGITS)


def rectified_size_px(scale: float = RECTIFIED_PX_PER_MM) -> Tuple[int, int]:
    return int(round(PAGE_W_MM * scale)), int(round(PAGE_H_MM * scale))


def marker_centers_px(scale: float = RECTIFIED_PX_PER_MM) -> List[Tuple[float, float]]:
    """Marker centres in rectified-pixel space, order: tl, tr, br, bl."""
    return [(MARKER_CENTERS_MM[k][0] * scale, MARKER_CENTERS_MM[k][1] * scale)
            for k in ("tl", "tr", "br", "bl")]
