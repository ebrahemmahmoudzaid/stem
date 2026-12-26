package com.smartgrade.smartgrade.omr;

import org.opencv.core.Core;
import org.opencv.core.CvType;
import org.opencv.core.Mat;
import org.opencv.core.MatOfInt;
import org.opencv.core.MatOfPoint;
import org.opencv.core.MatOfPoint2f;
import org.opencv.core.Point;
import org.opencv.core.Rect;
import org.opencv.core.Scalar;
import org.opencv.core.Size;
import org.opencv.imgcodecs.Imgcodecs;
import org.opencv.imgproc.Imgproc;
import org.opencv.imgproc.Moments;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * SmartGrade on-device OMR engine (classical Computer Vision with OpenCV, NOT a trained model).
 *
 * <p>Line-by-line port of backend/app/services/omr_service.py so the phone and the optional
 * server read sheets identically. Uses only org.opencv core/imgproc/imgcodecs, so the same
 * class runs on Android (org.opencv:opencv AAR) and on a desktop JVM (for tests).
 *
 * <p>Pipeline: load -> find 4 corner markers -> order (fixes rotation) -> perspective warp to
 * template space -> grayscale -> Gaussian blur -> adaptive threshold -> fill ratio per bubble
 * -> empty / partial / filled -> answered / blank / multiple / needs_review.
 * It never invents an answer: anything ambiguous returns selected = null.
 */
public final class OmrEngine {

    public static final String CLASSIFIER_NAME = "fill_ratio_v1";
    static final String EMPTY = "empty", PARTIAL = "partial", FILLED = "filled";

    private final double emptyMax;
    private final double filledMin;
    private final double scale;

    public OmrEngine() {
        this(0.20, 0.60, SheetTemplate.RECTIFIED_PX_PER_MM);
    }

    public OmrEngine(double emptyMax, double filledMin, double scale) {
        this.emptyMax = emptyMax;
        this.filledMin = filledMin;
        this.scale = scale;
    }

    // ------------------------------------------------------------------ results
    public static final class QuestionReading {
        public final int questionNumber;
        public final String selected;          // "A".."D" or null
        public final String status;            // answered | blank | multiple | needs_review
        public final double confidence;
        public final List<Double> fillRatios;
        public final List<String> marked;

        QuestionReading(int q, String selected, String status, double conf, List<Double> ratios, List<String> marked) {
            this.questionNumber = q;
            this.selected = selected;
            this.status = status;
            this.confidence = conf;
            this.fillRatios = ratios;
            this.marked = marked;
        }

        public Map<String, Object> toMap() {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("question_number", questionNumber);
            m.put("selected", selected);
            m.put("status", status);
            m.put("confidence", confidence);
            m.put("fill_ratios", fillRatios);
            m.put("marked", marked);
            return m;
        }
    }

    public static final class IdReading {
        public final String value;             // null if any column unreadable
        public final boolean confident;
        public final List<Integer> digits;     // null entries for unreadable columns

        IdReading(String value, boolean confident, List<Integer> digits) {
            this.value = value;
            this.confident = confident;
            this.digits = digits;
        }

        public Map<String, Object> toMap() {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("value", value);
            m.put("confident", confident);
            m.put("digits", digits);
            return m;
        }
    }

    public static final class Result {
        public final List<QuestionReading> questions;
        public final IdReading studentId;
        public final IdReading examId;
        public final List<String> warnings;
        public final long elapsedMs;

        Result(List<QuestionReading> q, IdReading s, IdReading e, List<String> w, long ms) {
            questions = q;
            studentId = s;
            examId = e;
            warnings = w;
            elapsedMs = ms;
        }

        public Map<String, Object> toMap() {
            Map<String, Object> m = new LinkedHashMap<>();
            List<Map<String, Object>> qs = new ArrayList<>();
            for (QuestionReading q : questions) qs.add(q.toMap());
            m.put("questions", qs);
            m.put("student_id", studentId.toMap());
            m.put("exam_id", examId.toMap());
            m.put("classifier", CLASSIFIER_NAME);
            m.put("warnings", warnings);
            m.put("elapsed_ms", elapsedMs);
            return m;
        }
    }

    // ------------------------------------------------------------ classifier
    /** Returns {label, confidence}; same rules as FillRatioClassifier in Python. */
    Object[] classify(double fr) {
        if (fr >= filledMin) {
            return new Object[]{FILLED, Math.min(1.0, 0.6 + (fr - filledMin) / (1 - filledMin) * 0.8)};
        }
        if (fr <= emptyMax) {
            return new Object[]{EMPTY, Math.min(1.0, 0.6 + (emptyMax - fr) / emptyMax * 0.8)};
        }
        double mid = (emptyMax + filledMin) / 2;
        double dist = Math.abs(fr - mid) / ((filledMin - emptyMax) / 2);
        return new Object[]{PARTIAL, 0.3 + 0.2 * dist};
    }

    // ------------------------------------------------------------ detection
    private static List<double[]> findMarkerCandidates(Mat gray) {
        int h = gray.rows(), w = gray.cols();
        Mat blur = new Mat(), th = new Mat();
        Mat kernel = Mat.ones(3, 3, CvType.CV_8U);
        Mat thCopy = null;
        Mat hierarchy = new Mat();
        List<MatOfPoint> contours = new ArrayList<>();
        Mat mask = null;
        try {
            Imgproc.GaussianBlur(gray, blur, new Size(5, 5), 0);
            Imgproc.threshold(blur, th, 0, 255, Imgproc.THRESH_BINARY_INV + Imgproc.THRESH_OTSU);
            Imgproc.morphologyEx(th, th, Imgproc.MORPH_OPEN, kernel);
            thCopy = th.clone();
            Imgproc.findContours(thCopy, contours, hierarchy, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE);
            double imgArea = (double) h * w;
            List<double[]> cands = new ArrayList<>();
            mask = Mat.zeros(th.size(), CvType.CV_8U);
            for (MatOfPoint c : contours) {
                double area = Imgproc.contourArea(c);
                if (area < imgArea * 0.00015 || area > imgArea * 0.02) continue;
                Rect r = Imgproc.boundingRect(c);
                double aspect = r.width / (double) r.height;
                if (aspect < 0.6 || aspect > 1.6) continue;
                MatOfInt hullIdx = new MatOfInt();
                MatOfPoint hullMat = null;
                MatOfPoint2f c2f = null;
                MatOfPoint2f approx = null;
                try {
                    Imgproc.convexHull(c, hullIdx);
                    Point[] pts = c.toArray();
                    int[] idx = hullIdx.toArray();
                    Point[] hullPts = new Point[idx.length];
                    for (int i = 0; i < idx.length; i++) hullPts[i] = pts[idx[i]];
                    hullMat = new MatOfPoint(hullPts);
                    double hullArea = Imgproc.contourArea(hullMat);
                    if (hullArea <= 0 || area / hullArea < 0.85) continue;
                    if (area / ((double) r.width * r.height) < 0.6) continue;
                    c2f = new MatOfPoint2f(pts);
                    approx = new MatOfPoint2f();
                    Imgproc.approxPolyDP(c2f, approx, 0.06 * Imgproc.arcLength(c2f, true), true);
                    int n = approx.rows();
                    if (n < 4 || n > 6) continue;
                    mask.setTo(new Scalar(0));
                    Imgproc.drawContours(mask, Collections.singletonList(c), -1, new Scalar(255), -1);
                    if (Core.mean(th, mask).val[0] < 200) continue;
                    Moments m = Imgproc.moments(c);
                    cands.add(new double[]{m.m10 / m.m00, m.m01 / m.m00, area});
                } finally {
                    hullIdx.release();
                    if (hullMat != null) hullMat.release();
                    if (c2f != null) c2f.release();
                    if (approx != null) approx.release();
                }
            }
            return cands;
        } finally {
            blur.release();
            th.release();
            kernel.release();
            if (thCopy != null) thCopy.release();
            hierarchy.release();
            if (mask != null) mask.release();
            for (MatOfPoint c : contours) c.release();
        }
    }

    private static double[][] selectMarkers(List<double[]> cands, int rows, int cols) throws OmrException {
        if (cands.size() < 4) {
            throw new OmrException("Could not find the 4 corner markers (found " + cands.size()
                    + "). Make sure the whole sheet is visible and well lit.");
        }
        double[] areas = new double[cands.size()];
        for (int i = 0; i < areas.length; i++) areas[i] = cands.get(i)[2];
        double[] sorted = areas.clone();
        Arrays.sort(sorted);
        double[] top = Arrays.copyOfRange(sorted, sorted.length - 4, sorted.length);
        double ref = (top[1] + top[2]) / 2.0; // median of 4 values
        List<double[]> pool = new ArrayList<>();
        for (double[] c : cands) if (c[2] >= 0.4 * ref && c[2] <= 2.5 * ref) pool.add(c);
        if (pool.size() < 4) {
            List<double[]> s = new ArrayList<>(cands);
            s.sort((a, b) -> Double.compare(a[2], b[2]));
            pool = s.subList(s.size() - 4, s.size());
        }
        int iMinS = 0, iMaxD = 0, iMaxS = 0, iMinD = 0;
        for (int i = 0; i < pool.size(); i++) {
            double[] p = pool.get(i);
            double s = p[0] + p[1], d = p[0] - p[1];
            double[] a = pool.get(iMinS), b = pool.get(iMaxD), c = pool.get(iMaxS), e = pool.get(iMinD);
            if (s < a[0] + a[1]) iMinS = i;
            if (d > b[0] - b[1]) iMaxD = i;
            if (s > c[0] + c[1]) iMaxS = i;
            if (d < e[0] - e[1]) iMinD = i;
        }
        double[][] chosen = {
                {pool.get(iMinS)[0], pool.get(iMinS)[1]}, {pool.get(iMaxD)[0], pool.get(iMaxD)[1]},
                {pool.get(iMaxS)[0], pool.get(iMaxS)[1]}, {pool.get(iMinD)[0], pool.get(iMinD)[1]}};
        Set<Integer> distinct = new HashSet<>(Arrays.asList(iMinS, iMaxD, iMaxS, iMinD));
        if (distinct.size() < 4) throw new OmrException("Corner markers are ambiguous; retake the photo.");
        MatOfPoint2f quad = new MatOfPoint2f(
                new Point(chosen[0][0], chosen[0][1]), new Point(chosen[1][0], chosen[1][1]),
                new Point(chosen[2][0], chosen[2][1]), new Point(chosen[3][0], chosen[3][1]));
        double quadArea;
        try {
            quadArea = Imgproc.contourArea(quad);
        } finally {
            quad.release();
        }
        if (quadArea < (double) rows * cols * 0.08) {
            throw new OmrException("Sheet appears too small in the image; move the camera closer.");
        }
        return chosen;
    }

    private boolean upsideDown(Mat warped) {
        int h = warped.rows();
        int c0 = (int) (30 * scale), c1 = (int) (180 * scale);
        Mat topBand = warped.submat((int) (22 * scale), (int) (34 * scale), c0, c1);
        Mat bottomBand = warped.submat(h - (int) (34 * scale), h - (int) (22 * scale), c0, c1);
        try {
            double top = Core.mean(topBand).val[0];
            double bottom = Core.mean(bottomBand).val[0];
            return top > bottom + 15;
        } finally {
            topBand.release();
            bottomBand.release();
        }
    }

    /** Locate markers and return a top-down grayscale view in template space. */
    public Mat rectify(Mat image) throws OmrException {
        if (image == null || image.empty()) throw new OmrException("Empty image");
        Mat gray = new Mat();
        Mat small = null;
        MatOfPoint2f src = null;
        MatOfPoint2f dst = null;
        Mat M = null;
        try {
            if (image.channels() == 3) Imgproc.cvtColor(image, gray, Imgproc.COLOR_BGR2GRAY);
            else if (image.channels() == 4) Imgproc.cvtColor(image, gray, Imgproc.COLOR_BGRA2GRAY);
            else {
                gray.release();
                gray = image.clone();
            }
            int maxSide = 1800;
            double ratio = 1.0;
            small = gray;
            if (Math.max(gray.rows(), gray.cols()) > maxSide) {
                ratio = maxSide / (double) Math.max(gray.rows(), gray.cols());
                small = new Mat();
                Imgproc.resize(gray, small, new Size(), ratio, ratio, Imgproc.INTER_AREA);
            }
            double[][] mk = selectMarkers(findMarkerCandidates(small), small.rows(), small.cols());
            for (double[] p : mk) {
                p[0] /= ratio;
                p[1] /= ratio;
            }
            // Marker rectangle is portrait; if it appears landscape the sheet is rotated ~90 deg.
            if (dist(mk[0], mk[1]) > dist(mk[0], mk[3])) {
                mk = new double[][]{mk[1], mk[2], mk[3], mk[0]};
            }
            src = new MatOfPoint2f(new Point(mk[0][0], mk[0][1]), new Point(mk[1][0], mk[1][1]),
                    new Point(mk[2][0], mk[2][1]), new Point(mk[3][0], mk[3][1]));
            double[][] d = SheetTemplate.MARKERS_MM;
            dst = new MatOfPoint2f(new Point(d[0][0] * scale, d[0][1] * scale),
                    new Point(d[1][0] * scale, d[1][1] * scale), new Point(d[2][0] * scale, d[2][1] * scale),
                    new Point(d[3][0] * scale, d[3][1] * scale));
            M = Imgproc.getPerspectiveTransform(src, dst);
            int W = (int) Math.rint(SheetTemplate.PAGE_W_MM * scale);
            int H = (int) Math.rint(SheetTemplate.PAGE_H_MM * scale);
            Mat warped = new Mat();
            Imgproc.warpPerspective(gray, warped, M, new Size(W, H), Imgproc.INTER_LINEAR, Core.BORDER_REPLICATE);
            if (upsideDown(warped)) Core.rotate(warped, warped, Core.ROTATE_180);
            return warped;
        } finally {
            if (small != null && small != gray) small.release();
            gray.release();
            if (src != null) src.release();
            if (dst != null) dst.release();
            if (M != null) M.release();
        }
    }

    private static double dist(double[] a, double[] b) {
        return Math.hypot(a[0] - b[0], a[1] - b[1]);
    }

    // ------------------------------------------------------------- reading
    Mat binarize(Mat warped) {
        Mat blur = new Mat(), bin = new Mat();
        try {
            Imgproc.GaussianBlur(warped, blur, new Size(5, 5), 0);
            int block = ((int) (SheetTemplate.BUBBLE_RADIUS_MM * scale * 6)) | 1;
            Imgproc.adaptiveThreshold(blur, bin, 255, Imgproc.ADAPTIVE_THRESH_MEAN_C, Imgproc.THRESH_BINARY_INV, block, 12);
            return bin;
        } finally {
            blur.release();
        }
    }

    /** Dark-pixel ratio inside 72% of the bubble radius (excludes the printed outline). */
    double fill(Mat binary, double[] centerMm) {
        int cx = (int) Math.rint(centerMm[0] * scale);
        int cy = (int) Math.rint(centerMm[1] * scale);
        int r = (int) Math.rint(SheetTemplate.BUBBLE_RADIUS_MM * scale);
        int inner = Math.max(2, (int) (r * 0.72));
        int y0 = Math.max(0, cy - r), y1 = Math.min(binary.rows(), cy + r + 1);
        int x0 = Math.max(0, cx - r), x1 = Math.min(binary.cols(), cx + r + 1);
        Mat patch = binary.submat(y0, y1, x0, x1);
        Mat mask = Mat.zeros(patch.size(), CvType.CV_8U);
        Mat both = new Mat();
        try {
            Imgproc.circle(mask, new Point(cx - x0, cy - y0), inner, new Scalar(255), -1);
            int total = Core.countNonZero(mask);
            Core.bitwise_and(patch, mask, both);
            return Core.countNonZero(both) / (double) Math.max(1, total);
        } finally {
            both.release();
            mask.release();
            patch.release();
        }
    }

    private static double r3(double v) {
        return Math.round(v * 1000.0) / 1000.0;
    }

    QuestionReading readQuestion(int q, Mat binary, int choicesCount) {
        double[][] bubbles = SheetTemplate.QUESTIONS_MM[q - 1];
        int allowed = choicesCount;
        choicesCount = SheetTemplate.MAX_CHOICES;
        double[] ratio = new double[choicesCount];
        String[] label = new String[choicesCount];
        double[] conf = new double[choicesCount];
        List<Double> ratios = new ArrayList<>();
        List<Integer> filled = new ArrayList<>(), partial = new ArrayList<>();
        for (int i = 0; i < choicesCount; i++) {
            ratio[i] = fill(binary, bubbles[i]);
            Object[] c = classify(ratio[i]);
            label[i] = (String) c[0];
            conf[i] = (Double) c[1];
            ratios.add(r3(ratio[i]));
            if (FILLED.equals(label[i])) filled.add(i);
            if (PARTIAL.equals(label[i])) partial.add(i);
        }
        List<String> marked = new ArrayList<>();
        for (int i : filled) marked.add(SheetTemplate.CHOICES[i]);

        for (int i = allowed; i < choicesCount; i++) {
            if (filled.contains(i) || partial.contains(i))
                return new QuestionReading(q, null, "needs_review", 0, ratios, marked);
        }
        if (filled.size() >= 2) {
            double s = 0;
            for (int i : filled) s += conf[i];
            return new QuestionReading(q, null, "multiple", r3(s / filled.size()), ratios, marked);
        }
        if (filled.size() == 1 && partial.isEmpty()) {
            int i = filled.get(0);
            double best = 0;
            for (int j = 0; j < choicesCount; j++) if (j != i) best = Math.max(best, ratio[j]);
            double margin = ratio[i] - best;
            double c = Math.min(conf[i], 0.5 + margin);
            return new QuestionReading(q, SheetTemplate.CHOICES[i], "answered", r3(Math.min(1.0, c)), ratios, marked);
        }
        if (!filled.isEmpty() || !partial.isEmpty()) {
            double c = Double.MAX_VALUE;
            for (int i : filled) c = Math.min(c, conf[i]);
            for (int i : partial) c = Math.min(c, conf[i]);
            for (int i : partial) marked.add(SheetTemplate.CHOICES[i] + "?");
            return new QuestionReading(q, null, "needs_review", r3(c), ratios, marked);
        }
        double c = Double.MAX_VALUE;
        for (double v : conf) c = Math.min(c, v);
        return new QuestionReading(q, null, "blank", r3(c), ratios, new ArrayList<>());
    }

    /** One clearly darkest bubble per column (relative: grey digits are printed inside). */
    IdReading readId(Mat binary, double[][][] columns) {
        List<Integer> digits = new ArrayList<>();
        boolean confident = true;
        for (double[][] col : columns) {
            double[] r = new double[col.length];
            Integer[] order = new Integer[col.length];
            for (int d = 0; d < col.length; d++) {
                r[d] = fill(binary, col[d]);
                order[d] = d;
            }
            Arrays.sort(order, (a, b) -> Double.compare(r[b], r[a]));  // stable, descending
            double top = r[order[0]], second = r[order[1]];
            if (top >= filledMin && top - second >= 0.3) {
                digits.add(order[0]);
            } else {
                digits.add(null);
                if (top >= filledMin) confident = false;
            }
        }
        if (digits.contains(null)) return new IdReading(null, false, digits);
        StringBuilder sb = new StringBuilder();
        for (Integer d : digits) sb.append(d);
        return new IdReading(sb.toString(), confident, digits);
    }

    public Result process(Mat image, int numQuestions, int choicesCount) throws OmrException {
        long t0 = System.currentTimeMillis();
        if (numQuestions < 1 || numQuestions > SheetTemplate.MAX_QUESTIONS) {
            throw new OmrException("num_questions must be 1.." + SheetTemplate.MAX_QUESTIONS);
        }
        if (choicesCount < 2 || choicesCount > SheetTemplate.MAX_CHOICES) {
            throw new OmrException("choices_count must be 2.." + SheetTemplate.MAX_CHOICES);
        }
        Mat warped = rectify(image);
        Mat binary = binarize(warped);
        try {
            List<QuestionReading> qs = new ArrayList<>();
            for (int q = 1; q <= numQuestions; q++) qs.add(readQuestion(q, binary, choicesCount));
            List<String> warnings = new ArrayList<>();
            List<Integer> extra = new ArrayList<>();
            for (int q = numQuestions + 1; q <= SheetTemplate.MAX_QUESTIONS; q++) {
                if (!"blank".equals(readQuestion(q, binary, choicesCount).status)) extra.add(q);
            }
            if (!extra.isEmpty()) {
                List<Integer> shown = extra.subList(0, Math.min(10, extra.size()));
                warnings.add("Marks found beyond question " + numQuestions + ": " + shown);
            }
            IdReading sid = readId(binary, SheetTemplate.STUDENT_ID_MM);
            IdReading eid = readId(binary, SheetTemplate.EXAM_ID_MM);
            if (lastRectified != null) lastRectified.release();
            lastRectified = warped;
            return new Result(qs, sid, eid, warnings, System.currentTimeMillis() - t0);
        } catch (RuntimeException | Error e) {
            warped.release();
            throw e;
        } finally {
            binary.release();
        }
    }

    /** Rectified grayscale sheet from the last successful process() (for preview/debug). */
    public Mat lastRectified;

    public Result processFile(String path, int numQuestions, int choicesCount) throws OmrException {
        // IMREAD_COLOR honours EXIF orientation (phone JPEGs are often stored rotated).
        Mat img = Imgcodecs.imread(path, Imgcodecs.IMREAD_COLOR);
        try {
            if (img == null || img.empty()) throw new OmrException("Cannot read image: " + path);
            return process(img, numQuestions, choicesCount);
        } finally {
            if (img != null) img.release();
        }
    }
}
