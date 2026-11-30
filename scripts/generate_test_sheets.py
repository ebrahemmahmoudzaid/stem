"""Generate synthetic SmartGrade answer sheets for testing the OMR engine.

Creates in sample_data/:
  answer_keys/sample_exam_answer_key.json  (exam + key + student + expectations)
  answer_sheets/*.jpg                       synthetic "photos"

Sheets (exam: 20 questions, key below, student 202401, exam id 001):
  sheet_01_perfect.jpg            all correct                       -> 20/20 (100%)
  sheet_02_mixed_80.jpg           16 correct, 3 wrong, 1 blank      -> 16/20 (80%)
  sheet_03_multi_partial.jpg      2 multiple + 1 partial + 2 blank  -> needs review
  sheet_04_photo_perspective.jpg  sheet 02 on a table: perspective, rotation, shading, noise
  sheet_05_upside_down.jpg        sheet 01 rotated 180 degrees
"""
from __future__ import annotations

import json
import os
import sys

import cv2
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "backend"))
sys.path.insert(0, os.path.join(ROOT, "scripts"))

from generate_bubble_sheet import render_png  # noqa: E402

KEY = ["A", "C", "B", "D", "A", "B", "C", "D", "A", "B",
       "C", "D", "A", "B", "C", "D", "B", "A", "D", "C"]
STUDENT = {"student_code": "202401", "full_name": "Sara Ahmed"}
EXAM = {"title": "Sample Math Quiz", "subject": "Mathematics", "total_questions": 20,
        "choices_count": 4, "description": "Synthetic demo exam for SmartGrade"}
EXAM_ID_ON_SHEET = "001"


def wrong_of(c):
    return "ABCD"[("ABCD".index(c) + 1) % 4]


def photo_effect(img, seed=0, angle=7.0):
    """Simulate a phone photo: place on a table, perspective, shading, blur, noise."""
    rng = np.random.default_rng(seed)
    h, w = img.shape[:2]
    H, W = int(h * 1.35), int(w * 1.4)
    bg = np.zeros((H, W, 3), np.uint8)
    bg[:] = (70, 95, 120)  # wooden-ish table
    bg = cv2.add(bg, rng.integers(0, 25, bg.shape, dtype=np.uint8))
    src = np.float32([[0, 0], [w, 0], [w, h], [0, h]])
    ox, oy = (W - w) / 2, (H - h) / 2
    dst = np.float32([[ox + 40, oy + 10], [ox + w - 10, oy + 60], [ox + w + 30, oy + h - 20], [ox - 20, oy + h + 15]])
    M = cv2.getPerspectiveTransform(src, dst)
    out = cv2.warpPerspective(img, M, (W, H), dst=bg, borderMode=cv2.BORDER_TRANSPARENT)
    R = cv2.getRotationMatrix2D((W / 2, H / 2), angle, 1.0)
    out = cv2.warpAffine(out, R, (W, H), borderValue=(70, 95, 120))
    # uneven lighting
    grad = np.tile(np.linspace(0.75, 1.05, W, dtype=np.float32), (H, 1))[..., None]
    out = np.clip(out.astype(np.float32) * grad, 0, 255)
    out = cv2.GaussianBlur(out, (3, 3), 0)
    out = np.clip(out + rng.normal(0, 6, out.shape), 0, 255).astype(np.uint8)
    return out


def build():
    sheets_dir = os.path.join(ROOT, "sample_data", "answer_sheets")
    keys_dir = os.path.join(ROOT, "sample_data", "answer_keys")
    os.makedirs(sheets_dir, exist_ok=True)
    os.makedirs(keys_dir, exist_ok=True)

    perfect = {i + 1: a for i, a in enumerate(KEY)}
    mixed = dict(perfect)
    for q in (3, 7, 12):
        mixed[q] = wrong_of(KEY[q - 1])
    del mixed[18]
    multi = dict(perfect)
    multi[2] = ["A", "C"]
    multi[9] = ["A", "B", "D"]
    multi[5] = ("partial", "A")
    del multi[14]
    del multi[20]

    sid, eid = STUDENT["student_code"], EXAM_ID_ON_SHEET
    specs = {
        "sheet_01_perfect.jpg": (render_png(answers=perfect, student_id=sid, exam_id=eid),
                                 {"correct": 20, "wrong": 0, "unanswered": 0, "needs_review": 0, "percentage": 100.0}),
        "sheet_02_mixed_80.jpg": (render_png(answers=mixed, student_id=sid, exam_id=eid),
                                  {"correct": 16, "wrong": 3, "unanswered": 1, "needs_review": 0, "percentage": 80.0}),
        "sheet_03_multi_partial.jpg": (render_png(answers=multi, student_id=sid, exam_id=eid),
                                       {"correct": 15, "wrong": 0, "unanswered": 2, "needs_review": 3, "percentage": 75.0}),
    }
    specs["sheet_04_photo_perspective.jpg"] = (photo_effect(specs["sheet_02_mixed_80.jpg"][0], seed=4),
                                               specs["sheet_02_mixed_80.jpg"][1])
    specs["sheet_05_upside_down.jpg"] = (cv2.rotate(photo_effect(specs["sheet_01_perfect.jpg"][0], seed=5, angle=-4),
                                                    cv2.ROTATE_180), specs["sheet_01_perfect.jpg"][1])
    expectations = {}
    for name, (img, exp) in specs.items():
        cv2.imwrite(os.path.join(sheets_dir, name), img, [cv2.IMWRITE_JPEG_QUALITY, 90])
        expectations[name] = exp
    meta = {"student": STUDENT, "exam": EXAM, "exam_id_on_sheet": EXAM_ID_ON_SHEET,
            "answer_key": KEY, "expected_results": expectations}
    with open(os.path.join(keys_dir, "sample_exam_answer_key.json"), "w") as f:
        json.dump(meta, f, indent=2)
    print(f"Wrote {len(specs)} sheets to {sheets_dir}")
    return meta


if __name__ == "__main__":
    build()
