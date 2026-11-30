"""Generate the printable SmartGrade bubble sheet (PDF) and a matching
raster rendering (PNG) from the shared template in
backend/app/services/sheet_template.py.

Usage:
    python scripts/generate_bubble_sheet.py                 # -> sample_data/smartgrade_bubble_sheet.pdf
    python scripts/generate_bubble_sheet.py -o my_sheet.pdf
"""
from __future__ import annotations

import argparse
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "backend"))

from app.services import sheet_template as T  # noqa: E402

TITLE = "SmartGrade"
SUBTITLE = "Smart Examination. Accurate Results."
INSTRUCTIONS = [
    "INSTRUCTIONS",
    "1. Use a dark pencil or black/blue pen.",
    "2. Fill the bubble completely.",
    "3. Mark only ONE answer per question.",
    "4. Erase changes completely.",
    "5. Bubble your Student ID and Exam ID.",
    "6. Do not fold or mark the corner squares.",
    "7. Answer only the questions your exam has;",
    "   leave the remaining rows empty.",
]


def draw_pdf(path: str) -> None:
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.units import mm
    from reportlab.pdfgen import canvas

    W, H = A4  # points
    c = canvas.Canvas(path, pagesize=A4)
    c.setTitle("SmartGrade Bubble Sheet")

    def X(xmm):
        return xmm * mm

    def Y(ymm):  # template is top-left origin; PDF is bottom-left
        return H - ymm * mm

    # Corner markers
    s = T.MARKER_SIZE_MM
    for cx, cy in T.MARKER_CENTERS_MM.values():
        c.setFillColorRGB(0, 0, 0)
        c.rect(X(cx - s / 2), Y(cy + s / 2), s * mm, s * mm, stroke=0, fill=1)

    # Header (dark band used by OMR to detect upside-down sheets)
    c.setFillColorRGB(0.05, 0.16, 0.36)
    c.rect(X(30), Y(34), 150 * mm, 12 * mm, stroke=0, fill=1)
    c.setFillColorRGB(1, 1, 1)
    c.setFont("Helvetica-Bold", 20)
    c.drawString(X(34), Y(30.5), TITLE)
    c.setFont("Helvetica-Oblique", 9)
    c.drawRightString(X(176), Y(30), SUBTITLE)

    c.setFillColorRGB(0, 0, 0)
    c.setFont("Helvetica", 9)
    c.drawString(X(22), Y(41), "Name: ______________________________________")
    c.drawString(X(122), Y(41), "Date: ____________  Signature: ________")

    def id_block(label, x0, cols):
        c.setFont("Helvetica-Bold", 8)
        c.drawString(X(x0 - 3), Y(46), label)
        for col in range(len(cols)):
            bx = x0 + col * T.ID_COL_PITCH_MM
            c.setLineWidth(0.6)
            c.rect(X(bx - 3), Y(53.5), 6 * mm, 5.5 * mm, stroke=1, fill=0)
        c.setFont("Helvetica", 5)
        for col in cols:
            for d, b in enumerate(col):
                c.setLineWidth(0.5)
                c.setStrokeColorRGB(0, 0, 0)
                c.circle(X(b.x_mm), Y(b.y_mm), b.r_mm * mm, stroke=1, fill=0)
                # light-grey digit so an empty bubble is not read as a mark
                c.setFillColorRGB(0.72, 0.72, 0.72)
                c.drawCentredString(X(b.x_mm), Y(b.y_mm + 0.65), str(d))
                c.setFillColorRGB(0, 0, 0)

    id_block("STUDENT ID", T.STUDENT_ID_X0_MM, T.student_id_bubbles())
    id_block("EXAM ID", T.EXAM_ID_X0_MM, T.exam_id_bubbles())

    # Instructions box
    c.setLineWidth(0.6)
    c.roundRect(X(110), Y(104), 80 * mm, 57 * mm, 3 * mm, stroke=1, fill=0)
    yy = 52.0
    for i, line in enumerate(INSTRUCTIONS):
        c.setFont("Helvetica-Bold" if i == 0 else "Helvetica", 8.5 if i == 0 else 7.5)
        c.drawString(X(114), Y(yy), line)
        yy += 5.2
    # Example of correct fill
    c.setFont("Helvetica", 7.5)
    c.drawString(X(114), Y(yy + 1), "Correct:")
    c.circle(X(130), Y(yy + 0.2), T.BUBBLE_RADIUS_MM * mm, stroke=1, fill=1)
    c.drawString(X(138), Y(yy + 1), "Wrong:")
    c.circle(X(152), Y(yy + 0.2), T.BUBBLE_RADIUS_MM * mm, stroke=1, fill=0)
    c.line(X(150.5), Y(yy + 1.5), X(153.5), Y(yy - 1.2))

    # Choice headers above each answer column
    c.setFont("Helvetica-Bold", 8)
    for col in range(T.Q_COLUMNS):
        q = col * T.Q_ROWS + 1
        for i, b in enumerate(T.question_bubbles(q)):
            c.drawCentredString(X(b.x_mm), Y(b.y_mm - 5.0), T.CHOICES[i])

    # Questions
    for q in range(1, T.MAX_QUESTIONS + 1):
        lx, ly = T.question_label_pos(q)
        c.setFont("Helvetica-Bold", 7.5)
        c.drawRightString(X(lx + 5.5), Y(ly + 0.9), f"{q}.")
        c.setLineWidth(0.6)
        for b in T.question_bubbles(q):
            c.circle(X(b.x_mm), Y(b.y_mm), b.r_mm * mm, stroke=1, fill=0)

    c.setFont("Helvetica", 6.5)
    c.drawCentredString(W / 2, Y(272), "SmartGrade fixed template v1 - supports 1 to 100 questions, choices A-D. "
                        "Do not write outside the boxes.")
    c.showPage()
    c.save()


def render_png(path: str = None, px_per_mm: float = 6.0, answers=None,
               student_id: str = None, exam_id: str = None):
    """Render the template (optionally filled) to a numpy BGR image using
    OpenCV. Used for synthetic test sheets. ``answers`` maps
    question -> choice string, list of choices, or ('partial', choice)."""
    import cv2
    import numpy as np

    Wp, Hp = int(T.PAGE_W_MM * px_per_mm), int(T.PAGE_H_MM * px_per_mm)
    img = np.full((Hp, Wp, 3), 255, np.uint8)

    def P(x, y):
        return int(round(x * px_per_mm)), int(round(y * px_per_mm))

    s = T.MARKER_SIZE_MM / 2
    for cx, cy in T.MARKER_CENTERS_MM.values():
        cv2.rectangle(img, P(cx - s, cy - s), P(cx + s, cy + s), (0, 0, 0), -1)
    cv2.rectangle(img, P(30, 22), P(180, 34), (92, 41, 13), -1)
    cv2.putText(img, TITLE, P(34, 31), cv2.FONT_HERSHEY_SIMPLEX, 0.25 * px_per_mm, (255, 255, 255), 2)
    r = int(round(T.BUBBLE_RADIUS_MM * px_per_mm))

    def bubble(b, fill=None):
        c = P(b.x_mm, b.y_mm)
        cv2.circle(img, c, r, (0, 0, 0), 1, cv2.LINE_AA)
        if fill == "full":
            cv2.circle(img, c, r - 1, (35, 35, 35), -1, cv2.LINE_AA)
        elif fill == "partial":  # a light tick / half-hearted mark
            cv2.circle(img, (c[0] - r // 3, c[1]), max(2, int(r * 0.36)), (60, 60, 60), -1, cv2.LINE_AA)

    for col_idx, cols in enumerate((T.student_id_bubbles(), T.exam_id_bubbles())):
        value = (student_id, exam_id)[col_idx]
        for ci, col in enumerate(cols):
            for d, b in enumerate(col):
                filled = value is not None and ci < len(value) and value[ci] == str(d)
                bubble(b, "full" if filled else None)

    answers = answers or {}
    for q in range(1, T.MAX_QUESTIONS + 1):
        lx, ly = T.question_label_pos(q)
        cv2.putText(img, str(q), P(lx, ly + 1), cv2.FONT_HERSHEY_SIMPLEX, 0.05 * px_per_mm, (0, 0, 0), 1)
        a = answers.get(q)
        for i, b in enumerate(T.question_bubbles(q)):
            ch = T.CHOICES[i]
            fill = None
            if isinstance(a, tuple) and a[0] == "partial":
                fill = "partial" if a[1] == ch else None
            elif isinstance(a, (list, set)):
                fill = "full" if ch in a else None
            elif a == ch:
                fill = "full"
            bubble(b, fill)
    if path:
        cv2.imwrite(path, img)
    return img


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--output", default=os.path.join(ROOT, "sample_data", "smartgrade_bubble_sheet.pdf"))
    ap.add_argument("--png", default=os.path.join(ROOT, "sample_data", "smartgrade_bubble_sheet_blank.png"))
    a = ap.parse_args()
    os.makedirs(os.path.dirname(a.output), exist_ok=True)
    draw_pdf(a.output)
    render_png(a.png)
    print(f"PDF written: {a.output}\nPNG written: {a.png}")


if __name__ == "__main__":
    main()
