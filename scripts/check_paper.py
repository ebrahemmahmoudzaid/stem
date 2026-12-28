"""Run after exporting SG_SAMPLE via flutter test test/papers_test.dart."""
import os
from pathlib import Path
import subprocess
import tempfile

import cv2
import numpy as np
import pymupdf

root = Path(__file__).resolve().parents[1]
src = root / "mobile/android/app/src/main/java/com/smartgrade/smartgrade/omr/PaperReader.java"
jar = os.environ["SMARTGRADE_OPENCV_JAR"]
doc = pymupdf.open(os.environ["SG_SAMPLE"])
pix = doc[0].get_pixmap(matrix=pymupdf.Matrix(3, 3), colorspace=pymupdf.csGRAY)
img = np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width)
marked = cv2.circle(img.copy(), (189, 603), 19, 0, -1)
matrix = cv2.getPerspectiveTransform(
    np.float32([[0, 0], [1785, 0], [1785, 2526], [0, 2526]]),
    np.float32([[120, 70], [1660, 140], [1760, 2420], [55, 2500]]),
)
# Simulate uneven classroom lighting / shadow across the sheet.
grad = np.linspace(0.62, 1.0, img.shape[1], dtype=np.float32)[None, :]
shadowed = np.clip(marked.astype(np.float32) * grad, 0, 255).astype(np.uint8)

with tempfile.TemporaryDirectory() as tmp:
    subprocess.run(["javac", "-cp", jar, "-d", tmp, src, root / "scripts/PaperCheck.java"], check=True)
    paths = []
    for name, sheet in {
        "blank": img,
        "marked": marked,
        "rotated": cv2.rotate(marked, cv2.ROTATE_90_CLOCKWISE),
        "skew": cv2.warpPerspective(marked, matrix, (1785, 2526), borderValue=245),
        "shadow": shadowed,
        "double": cv2.circle(marked.copy(), (189, 513), 19, 0, -1),
    }.items():
        target = Path(tmp) / (name + ".jpg")
        assert cv2.imwrite(str(target), sheet)
        paths.append(target)
    subprocess.run(["java", "-cp", jar + os.pathsep + tmp, "PaperCheck", *paths], check=True)
