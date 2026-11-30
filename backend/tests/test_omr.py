"""OMR engine tests on synthetic sheets rendered from the shared template."""
import cv2
import numpy as np
import pytest

from app.services import sheet_template as T
from app.services.omr_service import OMREngine, OMRError
from generate_bubble_sheet import render_png
from generate_test_sheets import photo_effect


@pytest.fixture(scope="module")
def engine():
    return OMREngine()


def test_template_capacity_and_no_overlap():
    centers = [(b.x_mm, b.y_mm) for q in range(1, 101) for b in T.question_bubbles(q)]
    centers += [(b.x_mm, b.y_mm) for col in T.student_id_bubbles() + T.exam_id_bubbles() for b in col]
    assert len(set(centers)) == len(centers) == 400 + 90
    pts = np.array(centers)
    d = np.sqrt(((pts[:, None] - pts[None]) ** 2).sum(-1)) + np.eye(len(pts)) * 1e9
    assert d.min() > 2 * T.BUBBLE_RADIUS_MM  # bubbles never overlap
    # every bubble lies inside the marker rectangle
    assert pts[:, 0].min() > 15 and pts[:, 0].max() < 195 and pts[:, 1].min() > 15 and pts[:, 1].max() < 282


@pytest.mark.parametrize("n", [20, 30, 50, 75, 100])
def test_variable_question_counts_same_template(engine, n):
    ans = {q: "ABCD"[(q * 7) % 4] for q in range(1, n + 1)}
    img = render_png(answers=ans)
    r = engine.process_array(img, num_questions=n)
    assert len(r.questions) == n
    assert all(q.status == "answered" and q.selected == ans[q.question_number] for q in r.questions)


def test_empty_sheet_all_blank(engine):
    r = engine.process_array(render_png(), num_questions=100)
    assert all(q.status == "blank" and q.selected is None for q in r.questions)
    assert r.student_id.value is None


def test_multiple_partial_never_invents_answer(engine):
    img = render_png(answers={1: ["A", "B"], 2: ("partial", "C"), 3: "D"})
    r = engine.process_array(img, num_questions=3)
    q1, q2, q3 = r.questions
    assert q1.status == "multiple" and q1.selected is None and q1.marked == ["A", "B"]
    assert q2.status == "needs_review" and q2.selected is None
    assert q3.status == "answered" and q3.selected == "D"


def test_ids_read(engine):
    r = engine.process_array(render_png(student_id="987654", exam_id="042"), num_questions=1)
    assert r.student_id.value == "987654" and r.exam_id.value == "042"


@pytest.mark.parametrize("rot", [None, cv2.ROTATE_180, cv2.ROTATE_90_CLOCKWISE, cv2.ROTATE_90_COUNTERCLOCKWISE])
def test_photo_perspective_and_rotation(engine, rot):
    ans = {q: "ABCD"[q % 4] for q in range(1, 41)}
    img = photo_effect(render_png(answers=ans, student_id="123456", exam_id="007"), seed=3)
    if rot is not None:
        img = cv2.rotate(img, rot)
    r = engine.process_array(img, num_questions=40)
    assert [q.selected for q in r.questions] == [ans[q] for q in range(1, 41)]
    assert r.student_id.value == "123456"


def test_marks_beyond_active_range_warn(engine):
    r = engine.process_array(render_png(answers={1: "A", 50: "B"}), num_questions=20)
    assert r.warnings and "50" in r.warnings[0]


def test_no_markers_raises(engine):
    with pytest.raises(OMRError):
        engine.process_array(np.full((1000, 700, 3), 255, np.uint8))


def test_invalid_args(engine):
    with pytest.raises(OMRError):
        engine.process_array(render_png(), num_questions=101)


def test_experimental_ml_classifier_plugs_in(tmp_path):
    """The ML plug-in point works (trained on synthetic patches only)."""
    import json
    from app.services.ml_classifier import CentroidBubbleClassifier, train
    eng = OMREngine()
    img = render_png(answers={q: ("partial", "B") if q % 3 == 0 else "A" for q in range(1, 31)})
    binary = eng._binarize(__import__("app.services.omr_service", fromlist=["rectify"]).rectify(img))
    samples = []
    for q in range(1, 31):
        for i, b in enumerate(T.question_bubbles(q)):
            ratio, patch = eng._fill(binary, b)
            label = ("partial" if i == 1 else "empty") if q % 3 == 0 else ("filled" if i == 0 else "empty")
            samples.append((label, ratio, patch))
    p = tmp_path / "m.json"
    p.write_text(json.dumps(train(samples)))
    ml = OMREngine(CentroidBubbleClassifier(str(p)))
    r = ml.process_array(render_png(answers={1: "C", 2: ("partial", "D")}), num_questions=3)
    assert r.classifier == "centroid_ml_experimental"
    assert r.questions[0].selected == "C" and r.questions[1].status == "needs_review"
    assert r.questions[2].status == "blank"


def test_real_printed_pdf_template(tmp_path, engine):
    """Rasterize the actual printable PDF, mark it, and read it back
    (guards against PDF/OMR drift). Skips if poppler's pdftoppm is absent."""
    import os, shutil, subprocess
    from generate_bubble_sheet import draw_pdf
    if not shutil.which("pdftoppm"):
        pytest.skip("pdftoppm not installed")
    pdf = tmp_path / "s.pdf"
    draw_pdf(str(pdf))
    subprocess.run(["pdftoppm", "-r", "150", "-png", str(pdf), str(tmp_path / "p")], check=True)
    img = cv2.imread(str(next(p for p in tmp_path.iterdir() if p.suffix == ".png")))
    s = img.shape[1] / T.PAGE_W_MM

    def fill(b, k=0.9):
        cv2.circle(img, (int(b.x_mm * s), int(b.y_mm * s)), int(b.r_mm * s * k), (40, 40, 40), -1)

    assert all(q.status == "blank" for q in engine.process_array(img).questions)
    ans = {q: "ABCD"[q % 4] for q in range(1, 76)}
    for q, a in ans.items():
        fill(T.question_bubbles(q)["ABCD".index(a)])
    for c, d in enumerate("314159"):
        fill(T.student_id_bubbles()[c][int(d)])
    for c, d in enumerate("012"):
        fill(T.exam_id_bubbles()[c][int(d)])
    r = engine.process_array(photo_effect(img, seed=11), num_questions=75)
    assert [q.selected for q in r.questions] == [ans[q] for q in range(1, 76)]
    assert r.student_id.value == "314159" and r.exam_id.value == "012"


def test_shipped_ml_model_loads_and_reads_sheet(engine):
    """The committed experimental model (synthetic-trained) loads and agrees
    with the rule-based reader on a synthetic sheet."""
    from app.services.ml_classifier import CentroidBubbleClassifier
    ml = OMREngine(CentroidBubbleClassifier())
    img = photo_effect(render_png(answers={1: "B", 2: ["A", "D"], 3: ("partial", "C")}), seed=21)
    r = ml.process_array(img, num_questions=4)
    assert [q.status for q in r.questions] == ["answered", "multiple", "needs_review", "blank"]
    assert r.questions[0].selected == "B"
