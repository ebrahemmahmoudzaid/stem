"""Parity: the Android OMR engine (Java, mobile/android/.../omr/OmrEngine.java)
must read sheets exactly like the Python engine.

The Java code is compiled with javac and run on a desktop JVM against OpenCV
for Java (org.openpnp:opencv, same org.opencv API as the Android AAR).
Skips if javac or the OpenCV jar is not available. Point SMARTGRADE_OPENCV_JAR
at the jar, or put it at tools/opencv-4.9.0.jar
(https://repo.maven.apache.org/maven2/org/openpnp/opencv/4.9.0-0/opencv-4.9.0-0.jar).
"""
import json
import os
import shutil
import sys
import subprocess

import cv2
import numpy as np
import pytest

from app.services import sheet_template as T
from app.services.omr_service import OMREngine, OMRError
from generate_bubble_sheet import render_png
from generate_test_sheets import photo_effect

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JAVA_SRC = os.path.join(ROOT, "mobile", "android", "app", "src", "main", "java", "com", "smartgrade", "smartgrade", "omr")
HARNESS = os.path.join(ROOT, "mobile", "omr_jvm_test", "OmrJvmCheck.java")


def _jar():
    for p in (os.environ.get("SMARTGRADE_OPENCV_JAR"), os.path.join(ROOT, "tools", "opencv-4.9.0.jar"),
              "/opt/cvjava/opencv-4.9.0.jar"):
        if p and os.path.exists(p):
            return p
    return None


@pytest.fixture(scope="module")
def java_runner(tmp_path_factory):
    jar = _jar()
    if not shutil.which("javac") or not jar:
        pytest.skip("javac or OpenCV-for-Java jar not available")
    out = tmp_path_factory.mktemp("javaout")
    srcs = [os.path.join(JAVA_SRC, f) for f in os.listdir(JAVA_SRC) if f.endswith(".java")] + [HARNESS]
    subprocess.run(["javac", "-cp", jar, "-d", str(out)] + srcs, check=True, capture_output=True)

    def run(n, choices, paths):
        p = subprocess.run(["java", "-cp", f"{jar}{os.pathsep}{out}", "OmrJvmCheck", str(n), str(choices)] + paths,
                           check=True, capture_output=True, text=True)
        return {d["path"]: d for d in (json.loads(l) for l in p.stdout.splitlines() if l.startswith("{"))}
    return run


def test_generated_java_template_is_up_to_date():
    r = subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "export_template.py"), "--check"],
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr


def _cases(tmp_path):
    rng = np.random.default_rng(5)
    ans = {q: "ABCD"[int(rng.integers(0, 4))] for q in range(1, 101)}
    ans[7] = ["A", "C"]
    ans[8] = ("partial", "B")
    for q in (11, 42, 99):
        ans.pop(q)
    base = render_png(answers=ans, student_id="246810", exam_id="013")
    imgs = {
        "flat": base,
        "photo": photo_effect(base, seed=1),
        "rot180": cv2.rotate(photo_effect(base, seed=2), cv2.ROTATE_180),
        "rot90cw": cv2.rotate(photo_effect(base, seed=3, angle=-5), cv2.ROTATE_90_CLOCKWISE),
        "rot90ccw": cv2.rotate(photo_effect(base, seed=4), cv2.ROTATE_90_COUNTERCLOCKWISE),
        "blank": render_png(),
        "no_markers": np.full((900, 700, 3), 255, np.uint8),
    }
    sheets = os.path.join(ROOT, "sample_data", "answer_sheets")
    paths = {}
    for k, im in imgs.items():
        p = str(tmp_path / f"{k}.jpg")
        cv2.imwrite(p, im, [cv2.IMWRITE_JPEG_QUALITY, 92])
        paths[k] = p
    for f in sorted(os.listdir(sheets)):
        paths[f] = os.path.join(sheets, f)
    return paths


@pytest.mark.parametrize("n,choices", [(100, 4), (20, 4), (30, 3)])
def test_java_engine_matches_python(java_runner, tmp_path, n, choices):
    paths = _cases(tmp_path)
    java = java_runner(n, choices, list(paths.values()))
    py = OMREngine()
    for name, path in paths.items():
        j = java[path]
        try:
            r = py.process_file(path, num_questions=n, choices_count=choices)
        except OMRError as e:
            assert not j["ok"], f"{name}: python failed ({e}) but java succeeded"
            assert "marker" in j["error"].lower()
            continue
        assert j["ok"], f"{name}: java failed: {j.get('error')}"
        jr = j["result"]
        assert jr["student_id"]["value"] == r.student_id.value, name
        assert jr["exam_id"]["value"] == r.exam_id.value, name
        assert jr["warnings"] == r.warnings, name
        assert len(jr["questions"]) == n
        for jq, pq in zip(jr["questions"], r.questions):
            ctx = f"{name} Q{pq.question_number}"
            assert (jq["selected"], jq["status"], jq["marked"]) == (pq.selected, pq.status, pq.marked), ctx
            # small ratio drift comes from different OpenCV versions (Java 4.9 vs Python 5.x)
            assert jq["fill_ratios"] == pytest.approx(pq.fill_ratios, abs=0.02), ctx
            assert jq["confidence"] == pytest.approx(pq.confidence, abs=0.02), ctx


def test_java_engine_reads_real_printed_pdf(java_runner, tmp_path):
    """Rasterized real PDF (grey digits in ID bubbles) read by the Java engine."""
    from generate_bubble_sheet import draw_pdf
    if not shutil.which("pdftoppm"):
        pytest.skip("pdftoppm not installed")
    pdf = tmp_path / "s.pdf"
    draw_pdf(str(pdf))
    subprocess.run(["pdftoppm", "-r", "150", "-png", str(pdf), str(tmp_path / "p")], check=True)
    img = cv2.imread(str(next(p for p in tmp_path.iterdir() if p.suffix == ".png")))
    s = img.shape[1] / T.PAGE_W_MM
    ans = {q: "ABCD"[(q * 3) % 4] for q in range(1, 51)}
    for q, a in ans.items():
        b = T.question_bubbles(q)["ABCD".index(a)]
        cv2.circle(img, (int(b.x_mm * s), int(b.y_mm * s)), int(b.r_mm * s * 0.9), (40, 40, 40), -1)
    for c, d in enumerate("777001"):
        b = T.student_id_bubbles()[c][int(d)]
        cv2.circle(img, (int(b.x_mm * s), int(b.y_mm * s)), int(b.r_mm * s * 0.9), (40, 40, 40), -1)
    path = str(tmp_path / "pdf_photo.jpg")
    cv2.imwrite(path, photo_effect(img, seed=8))
    j = java_runner(50, 4, [path])[path]
    assert j["ok"], j
    assert [q["selected"] for q in j["result"]["questions"]] == [ans[q] for q in range(1, 51)]
    assert j["result"]["student_id"]["value"] == "777001"

