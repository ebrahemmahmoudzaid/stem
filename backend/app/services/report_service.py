"""Student report generation (JSON summary + PDF export)."""
from __future__ import annotations

import io

from ..models import Submission

STATUS_LABEL = {"correct": "Correct", "wrong": "Wrong", "unanswered": "Unanswered",
                "needs_review": "Needs Review"}


def submission_summary(s: Submission) -> dict:
    return {
        "id": s.id,
        "student_id": s.student_id,
        "exam_id": s.exam_id,
        "student_code": s.student.student_code,
        "student_name": s.student.full_name,
        "exam_title": s.exam.title,
        "choices_count": s.exam.choices_count,
        "total_questions": s.total_questions,
        "correct_count": s.correct_count,
        "wrong_count": s.wrong_count,
        "unanswered_count": s.unanswered_count,
        "review_count": s.review_count,
        "percentage": s.percentage,
        "score": f"{s.correct_count}/{s.total_questions}",
        "warnings": [w for w in (s.warnings or "").split("\n") if w],
        "created_at": s.created_at,
    }


def submission_detail(s: Submission) -> dict:
    d = submission_summary(s)
    d["answers"] = [{
        "question_number": a.question_number, "selected_answer": a.selected_answer,
        "correct_answer": a.correct_answer, "status": a.status, "confidence": a.confidence,
        "manually_reviewed": bool(a.manually_reviewed),
    } for a in s.answers]
    return d


def submission_pdf(s: Submission) -> bytes:
    from reportlab.lib import colors
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.styles import getSampleStyleSheet
    from reportlab.lib.units import mm
    from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=18 * mm, rightMargin=18 * mm,
                            topMargin=15 * mm, bottomMargin=15 * mm, title="SmartGrade Report")
    st = getSampleStyleSheet()
    navy = colors.HexColor("#0D2A5C")
    el = [Paragraph(f"<font color='#0D2A5C'><b>SmartGrade</b></font> – Student Report", st["Title"]),
          Spacer(1, 4)]
    info = [
        ["Student", f"{s.student.full_name} ({s.student.student_code})"],
        ["Exam", f"{s.exam.title}  [{s.exam.subject}]"],
        ["Date", s.created_at.strftime("%Y-%m-%d %H:%M")],
        ["Total questions", str(s.total_questions)],
        ["Correct", str(s.correct_count)], ["Wrong", str(s.wrong_count)],
        ["Unanswered", str(s.unanswered_count)], ["Needs review", str(s.review_count)],
        ["Score", f"{s.correct_count}/{s.total_questions}   ({s.percentage:.1f}%)"],
    ]
    t = Table(info, colWidths=[45 * mm, 120 * mm])
    t.setStyle(TableStyle([("FONTNAME", (0, 0), (0, -1), "Helvetica-Bold"),
                           ("TEXTCOLOR", (0, 0), (0, -1), navy),
                           ("GRID", (0, 0), (-1, -1), 0.3, colors.lightgrey)]))
    el += [t, Spacer(1, 10), Paragraph("Question-level feedback", st["Heading2"])]
    rows = [["Q", "Student", "Correct", "Status", "Conf."]]
    color_for = {"correct": colors.HexColor("#DFF5E3"), "wrong": colors.HexColor("#FBE0E0"),
                 "unanswered": colors.HexColor("#EEEEEE"), "needs_review": colors.HexColor("#FFF3CD")}
    style = [("BACKGROUND", (0, 0), (-1, 0), navy), ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
             ("GRID", (0, 0), (-1, -1), 0.3, colors.lightgrey), ("FONTSIZE", (0, 0), (-1, -1), 8)]
    for i, a in enumerate(s.answers, start=1):
        rows.append([a.question_number, a.selected_answer or "-", a.correct_answer or "-",
                     STATUS_LABEL.get(a.status, a.status) + (" (teacher)" if a.manually_reviewed else ""),
                     f"{a.confidence:.2f}"])
        style.append(("BACKGROUND", (0, i), (-1, i), color_for.get(a.status, colors.white)))
    qt = Table(rows, colWidths=[15 * mm, 30 * mm, 30 * mm, 40 * mm, 20 * mm], repeatRows=1)
    qt.setStyle(TableStyle(style))
    el.append(qt)
    doc.build(el)
    return buf.getvalue()
