"""SmartGrade OMR engine (Computer Vision, NOT a trained AI model).

Pipeline
--------
1. Load image                     5. Grayscale
2. Find the 4 corner markers      6. Gaussian blur
3. Order them (fixes rotation)    7. Adaptive threshold (inverse)
4. Perspective warp to template   8. Measure fill ratio inside every bubble
9. Decide per question: answered / blank / multiple / uncertain

Recognition is fully independent of grading: this module only reports what
is on the paper. It never invents an answer – anything ambiguous is returned
with status ``needs_review`` (or ``multiple``) and ``selected=None``.

The per-bubble decision is delegated to a ``BubbleClassifier``; the default
is a deterministic fill-ratio classifier. A trainable classifier can be
plugged in later by implementing the same interface (see
``ml_classifier.py``).
"""
from __future__ import annotations

from dataclasses import dataclass, field, asdict
from typing import List, Optional, Protocol, Sequence, Tuple

import cv2
import numpy as np

from . import sheet_template as T


class OMRError(Exception):
    """Raised when the sheet cannot be located/processed."""


# ---------------------------------------------------------------------------
# Bubble classification interface
# ---------------------------------------------------------------------------
EMPTY, PARTIAL, FILLED = "empty", "partial", "filled"


class BubbleClassifier(Protocol):
    name: str

    def classify(self, fill_ratio: float, patch: np.ndarray) -> Tuple[str, float]:
        """Return (label in {empty, partial, filled}, confidence 0..1)."""


class FillRatioClassifier:
    """Rule-based classifier on the dark-pixel ratio inside a bubble."""

    name = "fill_ratio_v1"

    def __init__(self, empty_max: float = 0.20, filled_min: float = 0.60):
        self.empty_max = empty_max
        self.filled_min = filled_min

    def classify(self, fill_ratio: float, patch: np.ndarray) -> Tuple[str, float]:
        if fill_ratio >= self.filled_min:
            conf = min(1.0, 0.6 + (fill_ratio - self.filled_min) / (1 - self.filled_min) * 0.8)
            return FILLED, conf
        if fill_ratio <= self.empty_max:
            conf = min(1.0, 0.6 + (self.empty_max - fill_ratio) / self.empty_max * 0.8)
            return EMPTY, conf
        # In the grey zone -> partial mark, low confidence by construction
        mid = (self.empty_max + self.filled_min) / 2
        dist = abs(fill_ratio - mid) / ((self.filled_min - self.empty_max) / 2)
        return PARTIAL, 0.3 + 0.2 * dist


# ---------------------------------------------------------------------------
# Result structures
# ---------------------------------------------------------------------------
@dataclass
class QuestionReading:
    question_number: int
    selected: Optional[str]          # "A".."D" or None
    status: str                      # answered | blank | multiple | needs_review
    confidence: float
    fill_ratios: List[float] = field(default_factory=list)
    marked: List[str] = field(default_factory=list)  # choices that look filled


@dataclass
class IdReading:
    value: Optional[str]             # digits, None if any column unreadable
    confident: bool
    digits: List[Optional[int]] = field(default_factory=list)


@dataclass
class OMRResult:
    questions: List[QuestionReading]
    student_id: IdReading
    exam_id: IdReading
    classifier: str
    warnings: List[str] = field(default_factory=list)

    def to_dict(self) -> dict:
        return asdict(self)


# ---------------------------------------------------------------------------
# Sheet detection
# ---------------------------------------------------------------------------
def _order_points(pts: np.ndarray) -> np.ndarray:
    """Order 4 points as tl, tr, br, bl."""
    pts = np.asarray(pts, dtype=np.float32)
    s = pts.sum(axis=1)
    d = np.diff(pts, axis=1).ravel()
    return np.array([pts[np.argmin(s)], pts[np.argmin(d)],
                     pts[np.argmax(s)], pts[np.argmax(d)]], dtype=np.float32)


def _find_marker_candidates(gray: np.ndarray) -> List[Tuple[float, float, float]]:
    """Find solid, roughly square dark blobs. Returns (cx, cy, area)."""
    h, w = gray.shape
    blur = cv2.GaussianBlur(gray, (5, 5), 0)
    _, th = cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)
    th = cv2.morphologyEx(th, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    contours, _ = cv2.findContours(th, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
    img_area = float(h * w)
    cands = []
    for c in contours:
        area = cv2.contourArea(c)
        if area < img_area * 0.00015 or area > img_area * 0.02:
            continue
        x, y, bw, bh = cv2.boundingRect(c)
        aspect = bw / float(bh)
        if not 0.6 <= aspect <= 1.6:
            continue
        hull = cv2.convexHull(c)
        hull_area = cv2.contourArea(hull)
        if hull_area <= 0 or area / hull_area < 0.85:
            continue
        rect_fill = area / float(bw * bh)
        if rect_fill < 0.6:  # squares (even rotated 45deg) fill >= 0.5 of bbox; circles ~0.78
            continue
        approx = cv2.approxPolyDP(c, 0.06 * cv2.arcLength(c, True), True)
        if not 4 <= len(approx) <= 6:
            continue
        # must be solid: interior dark
        mask = np.zeros_like(th)
        cv2.drawContours(mask, [c], -1, 255, -1)
        if cv2.mean(th, mask=mask)[0] < 200:
            continue
        m = cv2.moments(c)
        cands.append((m["m10"] / m["m00"], m["m01"] / m["m00"], area))
    return cands


def _select_markers(cands, shape) -> np.ndarray:
    """Pick the 4 markers: the largest consistent-sized blobs forming the
    outermost quadrilateral."""
    if len(cands) < 4:
        raise OMRError(f"Could not find the 4 corner markers (found {len(cands)}). "
                       "Make sure the whole sheet is visible and well lit.")
    # Keep blobs whose area is close to the largest blobs' area
    areas = np.array([c[2] for c in cands])
    top = np.sort(areas)[-4:]
    ref = float(np.median(top))
    pool = [c for c in cands if 0.4 * ref <= c[2] <= 2.5 * ref]
    if len(pool) < 4:
        pool = sorted(cands, key=lambda c: c[2])[-4:]
    pts = np.array([(c[0], c[1]) for c in pool], dtype=np.float32)
    # Extreme points by sum/diff give the outer corners
    s = pts.sum(axis=1)
    d = pts[:, 0] - pts[:, 1]
    chosen = np.array([pts[np.argmin(s)], pts[np.argmax(d)],
                       pts[np.argmax(s)], pts[np.argmin(d)]], dtype=np.float32)
    if len({tuple(p) for p in chosen.tolist()}) < 4:
        raise OMRError("Corner markers are ambiguous; retake the photo.")
    quad_area = cv2.contourArea(chosen)
    if quad_area < shape[0] * shape[1] * 0.08:
        raise OMRError("Sheet appears too small in the image; move the camera closer.")
    return chosen


def _check_orientation(warped_gray: np.ndarray, scale: float) -> bool:
    """The title band near the top is printed dark; the bottom band is blank.
    Return True if the sheet looks upside-down."""
    h = warped_gray.shape[0]
    top = warped_gray[int(22 * scale):int(34 * scale), int(30 * scale):int(180 * scale)]
    bottom = warped_gray[h - int(34 * scale):h - int(22 * scale), int(30 * scale):int(180 * scale)]
    return float(top.mean()) > float(bottom.mean()) + 15


def rectify(image: np.ndarray, scale: float = T.RECTIFIED_PX_PER_MM) -> np.ndarray:
    """Locate markers and return a top-down grayscale view in template space."""
    if image is None or image.size == 0:
        raise OMRError("Empty image")
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY) if image.ndim == 3 else image.copy()
    # Work on a bounded size for speed; keep the ratio for mapping back.
    max_side = 1800
    ratio = 1.0
    if max(gray.shape) > max_side:
        ratio = max_side / max(gray.shape)
        small = cv2.resize(gray, None, fx=ratio, fy=ratio, interpolation=cv2.INTER_AREA)
    else:
        small = gray
    markers = _select_markers(_find_marker_candidates(small), small.shape) / ratio
    # Template marker rectangle is portrait (180 x 267 mm). If it appears
    # landscape, the sheet was rotated ~90deg: shift the corner order.
    if np.linalg.norm(markers[0] - markers[1]) > np.linalg.norm(markers[0] - markers[3]):
        markers = np.roll(markers, -1, axis=0)
    dst = np.array(T.marker_centers_px(scale), dtype=np.float32)
    M = cv2.getPerspectiveTransform(markers, dst)
    W, H = T.rectified_size_px(scale)
    warped = cv2.warpPerspective(gray, M, (W, H), flags=cv2.INTER_LINEAR,
                                 borderMode=cv2.BORDER_REPLICATE)
    if _check_orientation(warped, scale):
        warped = cv2.rotate(warped, cv2.ROTATE_180)
    return warped


# ---------------------------------------------------------------------------
# Bubble reading
# ---------------------------------------------------------------------------
class OMREngine:
    def __init__(self, classifier: Optional[BubbleClassifier] = None,
                 scale: float = T.RECTIFIED_PX_PER_MM):
        self.classifier = classifier or FillRatioClassifier()
        self.scale = scale

    def _binarize(self, warped: np.ndarray) -> np.ndarray:
        blur = cv2.GaussianBlur(warped, (5, 5), 0)
        block = int(T.BUBBLE_RADIUS_MM * self.scale * 6) | 1  # odd, >> bubble size
        return cv2.adaptiveThreshold(blur, 255, cv2.ADAPTIVE_THRESH_MEAN_C,
                                     cv2.THRESH_BINARY_INV, block, 12)

    def _fill(self, binary: np.ndarray, b: T.Bubble) -> Tuple[float, np.ndarray]:
        cx, cy, r = b.px(self.scale)
        inner = max(2, int(r * 0.72))  # exclude the printed outline
        y0, y1 = max(0, cy - r), min(binary.shape[0], cy + r + 1)
        x0, x1 = max(0, cx - r), min(binary.shape[1], cx + r + 1)
        patch = binary[y0:y1, x0:x1]
        mask = np.zeros_like(patch)
        cv2.circle(mask, (cx - x0, cy - y0), inner, 255, -1)
        vals = patch[mask > 0]
        ratio = float(np.count_nonzero(vals)) / max(1, vals.size)
        return ratio, patch

    def _classify(self, binary, bubbles: Sequence[T.Bubble]):
        out = []
        for b in bubbles:
            ratio, patch = self._fill(binary, b)
            label, conf = self.classifier.classify(ratio, patch)
            out.append((ratio, label, conf))
        return out

    def _read_question(self, q: int, binary, choices_count: int) -> QuestionReading:
        res = self._classify(binary, T.question_bubbles(q))
        ratios = [round(r, 3) for r, _, _ in res]
        labels = [l for _, l, _ in res]
        filled = [i for i, l in enumerate(labels) if l == FILLED]
        partial = [i for i, l in enumerate(labels) if l == PARTIAL]
        marked = [T.CHOICES[i] for i in filled]

        if any(i >= choices_count for i in filled + partial):
            return QuestionReading(q, None, "needs_review", 0.0, ratios, marked)
        if len(filled) >= 2:
            conf = float(np.mean([res[i][2] for i in filled]))
            return QuestionReading(q, None, "multiple", round(conf, 3), ratios, marked)
        if len(filled) == 1 and not partial:
            i = filled[0]
            others = sorted((r for j, (r, _, _) in enumerate(res) if j != i), reverse=True)
            margin = res[i][0] - (others[0] if others else 0.0)
            conf = min(res[i][2], 0.5 + margin)
            return QuestionReading(q, T.CHOICES[i], "answered", round(min(1.0, conf), 3), ratios, marked)
        if filled or partial:
            # one filled + a partial erasure, or only partial marks -> human review
            conf = float(min(res[i][2] for i in filled + partial))
            return QuestionReading(q, None, "needs_review", round(conf, 3), ratios,
                                   marked + [T.CHOICES[i] + "?" for i in partial])
        conf = float(min(c for _, _, c in res))
        return QuestionReading(q, None, "blank", round(conf, 3), ratios, [])

    def _read_id(self, binary, columns: List[List[T.Bubble]]) -> IdReading:
        """Each column must contain exactly one clearly darkest bubble.
        Decided relatively (top vs. runner-up) because the printed digits
        inside ID bubbles add some ink to every empty bubble."""
        digits: List[Optional[int]] = []
        confident = True
        filled_min = getattr(self.classifier, "filled_min", 0.6)
        for col in columns:
            ratios = [self._fill(binary, b)[0] for b in col]
            order = sorted(range(10), key=lambda d: ratios[d], reverse=True)
            top, second = ratios[order[0]], ratios[order[1]]
            if top >= filled_min and top - second >= 0.3:
                digits.append(order[0])
            else:
                digits.append(None)
                if top >= filled_min:  # two strong marks in a column
                    confident = False
        if any(d is None for d in digits):
            return IdReading(None, False, digits)
        return IdReading("".join(str(d) for d in digits), confident, digits)

    def process_array(self, image: np.ndarray, num_questions: int = T.MAX_QUESTIONS,
                      choices_count: int = T.MAX_CHOICES) -> OMRResult:
        if not 1 <= num_questions <= T.MAX_QUESTIONS:
            raise OMRError(f"num_questions must be 1..{T.MAX_QUESTIONS}")
        if not 2 <= choices_count <= T.MAX_CHOICES:
            raise OMRError(f"choices_count must be 2..{T.MAX_CHOICES}")
        warped = rectify(image, self.scale)
        binary = self._binarize(warped)
        questions = [self._read_question(q, binary, choices_count)
                     for q in range(1, num_questions + 1)]
        warnings = []
        # Marks outside the active range are reported (sheet/exam mismatch hint)
        extra = [q for q in range(num_questions + 1, T.MAX_QUESTIONS + 1)
                 if self._read_question(q, binary, choices_count).status != "blank"]
        if extra:
            warnings.append(f"Marks found beyond question {num_questions}: {extra[:10]}")
        return OMRResult(
            questions=questions,
            student_id=self._read_id(binary, T.student_id_bubbles()),
            exam_id=self._read_id(binary, T.exam_id_bubbles()),
            classifier=self.classifier.name,
            warnings=warnings,
        )

    def process_file(self, path: str, **kw) -> OMRResult:
        img = cv2.imread(path)
        if img is None:
            raise OMRError(f"Cannot read image: {path}")
        return self.process_array(img, **kw)

    def process_bytes(self, data: bytes, **kw) -> OMRResult:
        arr = np.frombuffer(data, dtype=np.uint8)
        img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        if img is None:
            raise OMRError("Uploaded file is not a valid image")
        return self.process_array(img, **kw)

    def read_header(self, image: np.ndarray) -> Tuple[IdReading, IdReading]:
        binary = self._binarize(rectify(image, self.scale))
        return (self._read_id(binary, T.student_id_bubbles()),
                self._read_id(binary, T.exam_id_bubbles()))


_default_engine: Optional[OMREngine] = None


def get_default_engine() -> OMREngine:
    """Engine used by the API. Set SMARTGRADE_CLASSIFIER=ml to use the
    experimental centroid classifier (train it with
    scripts/train_bubble_classifier.py). Falls back to fill-ratio rules,
    with a logged warning, if the model cannot be loaded."""
    global _default_engine
    if _default_engine is None:
        import logging
        import os
        clf = None
        if os.environ.get("SMARTGRADE_CLASSIFIER", "").lower() == "ml":
            try:
                from .ml_classifier import CentroidBubbleClassifier
                clf = CentroidBubbleClassifier()
                logging.getLogger("smartgrade").info("OMR classifier: experimental centroid ML model")
            except Exception as exc:  # noqa: BLE001
                logging.getLogger("smartgrade").warning(
                    "SMARTGRADE_CLASSIFIER=ml but model could not be loaded (%s); using fill-ratio rules. "
                    "Run scripts/train_bubble_classifier.py", exc)
        _default_engine = OMREngine(clf)
    return _default_engine
