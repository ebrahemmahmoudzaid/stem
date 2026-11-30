"""Train the EXPERIMENTAL bubble classifier (empty / partial / filled).

What it does (honestly):
* Renders synthetic SmartGrade sheets from the shared template with known
  marks (full fills of varying darkness/size, partial ticks, blanks), runs
  them through the same OpenCV rectify + threshold pipeline as the API, and
  cuts out every bubble patch with its known label.
* Fits a nearest-centroid model on 3 features per patch (fill ratio,
  centre fill, patch ink) and evaluates on a held-out synthetic set.
* Saves backend/app/services/bubble_centroids.json.

It is trained on SYNTHETIC data only. To train on real sheets, add real
labelled crops to `samples` (same (label, ratio, patch) format) - e.g. from
graded submissions a teacher has reviewed.

Usage:
    python scripts/train_bubble_classifier.py
    set SMARTGRADE_CLASSIFIER=ml   (Windows)  then start the backend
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

from app.services import sheet_template as T  # noqa: E402
from app.services.ml_classifier import DEFAULT_MODEL, CentroidBubbleClassifier, train  # noqa: E402
from app.services.omr_service import OMREngine, rectify  # noqa: E402
from generate_bubble_sheet import render_png  # noqa: E402
from generate_test_sheets import photo_effect  # noqa: E402

QUESTIONS = 100


def synth_sheet(rng: np.random.Generator, photo: bool):
    """Returns (image, labels) where labels[(q, choice_idx)] in {empty, partial, filled}."""
    px = 6.0
    img = render_png(px_per_mm=px)
    labels = {}
    r_px = T.BUBBLE_RADIUS_MM * px
    for q in range(1, QUESTIONS + 1):
        kind = rng.choice(["filled", "filled", "partial", "blank", "double"])
        picks = list(rng.choice(4, size=2, replace=False))
        for i, b in enumerate(T.question_bubbles(q)):
            c = (int(round(b.x_mm * px)), int(round(b.y_mm * px)))
            lab = "empty"
            if (kind == "filled" and i == picks[0]) or (kind == "double" and i in picks):
                shade = int(rng.integers(15, 90))           # pen .. light pencil
                rad = int(round(r_px * rng.uniform(0.8, 1.0)))
                cv2.circle(img, c, rad, (shade,) * 3, -1, cv2.LINE_AA)
                lab = "filled"
            elif kind == "partial" and i == picks[0]:
                shade = int(rng.integers(40, 110))
                if rng.random() < 0.5:                       # small blob off-centre
                    off = int(r_px * rng.uniform(0.1, 0.35))
                    cv2.circle(img, (c[0] - off, c[1]), int(r_px * rng.uniform(0.3, 0.4)), (shade,) * 3, -1)
                else:                                        # tick / stroke
                    cv2.line(img, (c[0] - int(r_px * .6), c[1]), (c[0] + int(r_px * .5), c[1] - int(r_px * .2)),
                             (shade,) * 3, max(2, int(r_px * 0.3)))
                lab = "partial"
            labels[(q, i)] = lab
    if photo:
        img = photo_effect(img, seed=int(rng.integers(0, 10_000)), angle=float(rng.uniform(-8, 8)))
    return img, labels


def extract(engine: OMREngine, img, labels):
    binary = engine._binarize(rectify(img))
    out = []
    for (q, i), lab in labels.items():
        ratio, patch = engine._fill(binary, T.question_bubbles(q)[i])
        out.append((lab, ratio, patch))
    return out


def main(n_train: int = 12, n_test: int = 4, seed: int = 7, out_path: str = DEFAULT_MODEL):
    rng = np.random.default_rng(seed)
    engine = OMREngine()
    train_s, test_s = [], []
    for k in range(n_train + n_test):
        img, labels = synth_sheet(rng, photo=(k % 2 == 1))
        (train_s if k < n_train else test_s).extend(extract(engine, img, labels))
    model = train(train_s)
    model["meta"] = {"trained_on": "synthetic sheets only", "train_samples": len(train_s),
                     "test_samples": len(test_s), "features": ["fill_ratio", "center_fill", "patch_ink"]}
    with open(out_path, "w") as f:
        json.dump(model, f, indent=2)

    clf = CentroidBubbleClassifier(out_path)
    rule = engine.classifier
    labs = ("empty", "partial", "filled")
    for name, c in (("centroid ML", clf), ("fill-ratio rules", rule)):
        conf = {a: {b: 0 for b in labs} for a in labs}
        for lab, ratio, patch in test_s:
            conf[lab][c.classify(ratio, patch)[0]] += 1
        acc = sum(conf[l][l] for l in labs) / len(test_s)
        print(f"\n{name}: held-out synthetic accuracy {acc:.3f}")
        print("   true\\pred  " + "  ".join(f"{l:>8}" for l in labs))
        for l in labs:
            print(f"   {l:>9}  " + "  ".join(f"{conf[l][p]:>8}" for p in labs))
        model["meta"][f"test_accuracy_{name.split()[0]}"] = round(acc, 4)
    with open(out_path, "w") as f:
        json.dump(model, f, indent=2)
    print(f"\nModel saved: {out_path}")
    return model


if __name__ == "__main__":
    main()
