"""EXPERIMENTAL machine-learning bubble classifier (optional).

This is a tiny nearest-centroid classifier over hand-crafted features of a
bubble patch. It is trained only on SYNTHETIC bubbles produced by
scripts/train_bubble_classifier.py – it has not been trained on real
scanned sheets and is NOT used by default. It exists to demonstrate the
plug-in point (``BubbleClassifier`` protocol in omr_service.py) for a
future model trained on real labelled data.

Train: python scripts/train_bubble_classifier.py  (writes bubble_centroids.json)
Enable with env var SMARTGRADE_CLASSIFIER=ml.
"""
from __future__ import annotations

import json
import os
from typing import Tuple

import numpy as np

DEFAULT_MODEL = os.path.join(os.path.dirname(__file__), "bubble_centroids.json")
LABELS = ("empty", "partial", "filled")


def features(fill_ratio: float, patch: np.ndarray) -> np.ndarray:
    p = (patch > 0).astype(np.float32) if patch.size else np.zeros((3, 3), np.float32)
    h, w = p.shape
    center = p[h // 4: 3 * h // 4, w // 4: 3 * w // 4]
    return np.array([fill_ratio, float(center.mean()) if center.size else 0.0, float(p.mean())],
                    dtype=np.float32)


class CentroidBubbleClassifier:
    name = "centroid_ml_experimental"

    def __init__(self, model_path: str = DEFAULT_MODEL):
        with open(model_path) as f:
            m = json.load(f)
        self.centroids = {k: np.array(v, dtype=np.float32) for k, v in m["centroids"].items()}

    def classify(self, fill_ratio: float, patch: np.ndarray) -> Tuple[str, float]:
        f = features(fill_ratio, patch)
        d = {k: float(np.linalg.norm(f - c)) for k, c in self.centroids.items()}
        ranked = sorted(d.items(), key=lambda kv: kv[1])
        best, second = ranked[0], ranked[1]
        conf = 1.0 - best[1] / (best[1] + second[1] + 1e-6)  # 0.5 = tie, 1.0 = sure
        return best[0], round(conf, 3)


def train(samples) -> dict:
    """samples: iterable of (label, fill_ratio, patch)."""
    buckets = {k: [] for k in LABELS}
    for label, ratio, patch in samples:
        buckets[label].append(features(ratio, patch))
    return {"centroids": {k: np.mean(v, axis=0).tolist() for k, v in buckets.items() if v},
            "counts": {k: len(v) for k, v in buckets.items()}}
