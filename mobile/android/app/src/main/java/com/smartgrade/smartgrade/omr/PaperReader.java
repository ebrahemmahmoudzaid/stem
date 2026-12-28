package com.smartgrade.smartgrade.omr;

import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.opencv.core.*;
import org.opencv.imgcodecs.Imgcodecs;
import org.opencv.imgproc.Imgproc;
import org.opencv.objdetect.QRCodeDetector;

/**
 * On-device multi-page exam reader (OpenCV, fully offline).
 * Coordinates match layout.dart scaled to 3 pixels per PDF point (1785 x 2526).
 */
public final class PaperReader implements AutoCloseable {
    public static final String ENGINE_NAME = "paper_reader_v2";
    private static final double EMPTY_MAX = 0.18;
    private static final double FILLED_MIN = 0.55;
    private static final int BUBBLE_RADIUS_PX = 24;
    private static final Pattern TOKEN_FIELD = Pattern.compile("\"t\"\\s*:\\s*\"([a-f0-9]{32})\"");

    // Allocated lazily after OpenCVLoader.initLocal() has loaded native libs.
    private Mat page;
    private String token;

    @Override
    public void close() {
        if (page != null) {
            page.release();
            page = null;
        }
        token = null;
    }

    private static String extractToken(String qrPayload) {
        if (qrPayload == null || qrPayload.isEmpty()) {
            return null;
        }
        String trimmed = qrPayload.trim();
        if (!trimmed.startsWith("{") || !trimmed.contains("\"v\":1")) {
            return null;
        }
        Matcher m = TOKEN_FIELD.matcher(trimmed);
        return m.find() ? m.group(1) : null;
    }

    private static Point[] corners(Mat src) {
        double ratio = 1.0;
        Mat work = src;
        if (Math.max(src.rows(), src.cols()) > 2000) {
            ratio = 2000.0 / Math.max(src.rows(), src.cols());
            work = new Mat();
            Imgproc.resize(src, work, new Size(), ratio, ratio, Imgproc.INTER_AREA);
        }

        Mat blur = new Mat();
        Mat mask = new Mat();
        Mat kernel = Mat.ones(3, 3, CvType.CV_8U);
        Mat hierarchy = new Mat();
        List<MatOfPoint> contours = new ArrayList<>();
        List<double[]> cands = new ArrayList<>();
        try {
            Imgproc.GaussianBlur(work, blur, new Size(5, 5), 0);
            int block = Math.max(51, Math.min(201, ((int) (Math.max(work.rows(), work.cols()) * 0.08)) | 1));
            Imgproc.adaptiveThreshold(
                    blur, mask, 255, Imgproc.ADAPTIVE_THRESH_MEAN_C, Imgproc.THRESH_BINARY_INV, block, 18);
            Imgproc.morphologyEx(mask, mask, Imgproc.MORPH_OPEN, kernel);
            Mat copy = mask.clone();
            try {
                Imgproc.findContours(copy, contours, hierarchy, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE);
            } finally {
                copy.release();
            }

            double totalArea = (double) work.rows() * work.cols();
            for (MatOfPoint c : contours) {
                double contourArea = Imgproc.contourArea(c);
                if (contourArea < totalArea * 0.00006 || contourArea > totalArea * 0.004) {
                    continue;
                }
                Rect r = Imgproc.boundingRect(c);
                double boxArea = r.area();
                double aspect = r.width / (double) Math.max(1, r.height);
                if (aspect < 0.55 || aspect > 1.8 || contourArea < 0.57 * boxArea) {
                    continue;
                }
                MatOfInt hullIdx = new MatOfInt();
                MatOfPoint hullMat = null;
                MatOfPoint2f c2f = null;
                MatOfPoint2f approx = null;
                Mat roi = null;
                try {
                    Imgproc.convexHull(c, hullIdx);
                    Point[] pts = c.toArray();
                    int[] idx = hullIdx.toArray();
                    Point[] hullPts = new Point[idx.length];
                    for (int i = 0; i < idx.length; i++) {
                        hullPts[i] = pts[idx[i]];
                    }
                    hullMat = new MatOfPoint(hullPts);
                    double hullArea = Imgproc.contourArea(hullMat);
                    if (hullArea <= 0 || contourArea / hullArea < 0.80) {
                        continue;
                    }
                    c2f = new MatOfPoint2f(pts);
                    approx = new MatOfPoint2f();
                    Imgproc.approxPolyDP(c2f, approx, 0.07 * Imgproc.arcLength(c2f, true), true);
                    int verts = approx.rows();
                    if (verts < 4 || verts > 6) {
                        continue;
                    }
                    roi = mask.submat(r);
                    double density = Core.countNonZero(roi) / boxArea;
                    if (density > 0.56) {
                        cands.add(new double[]{
                                (r.x + r.width * 0.5) / ratio,
                                (r.y + r.height * 0.5) / ratio,
                                contourArea
                        });
                    }
                } finally {
                    hullIdx.release();
                    if (hullMat != null) hullMat.release();
                    if (c2f != null) c2f.release();
                    if (approx != null) approx.release();
                    if (roi != null) roi.release();
                }
            }
        } finally {
            if (work != src) work.release();
            blur.release();
            mask.release();
            kernel.release();
            hierarchy.release();
            for (MatOfPoint c : contours) c.release();
        }

        if (cands.size() < 4) {
            throw new IllegalArgumentException("Show all four black corner squares");
        }

        // Keep blobs whose area is consistent with the 4 largest square markers.
        double[] areas = new double[cands.size()];
        for (int i = 0; i < cands.size(); i++) {
            areas[i] = cands.get(i)[2];
        }
        Arrays.sort(areas);
        double ref = (areas[areas.length - 3] + areas[areas.length - 2]) / 2.0;
        List<Point> pool = new ArrayList<>();
        for (double[] c : cands) {
            if (c[2] >= 0.35 * ref && c[2] <= 2.8 * ref) {
                pool.add(new Point(c[0], c[1]));
            }
        }
        if (pool.size() < 4) {
            cands.sort(Comparator.comparingDouble(a -> a[2]));
            pool.clear();
            for (int i = cands.size() - 4; i < cands.size(); i++) {
                pool.add(new Point(cands.get(i)[0], cands.get(i)[1]));
            }
        }

        Point[] found = new Point[4];
        int[][] dirs = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}};
        for (int i = 0; i < 4; i++) {
            final int dx = dirs[i][0], dy = dirs[i][1];
            found[i] = Collections.max(pool, Comparator.comparingDouble(p -> dx * p.x + dy * p.y));
        }

        MatOfPoint polygon = new MatOfPoint(found);
        double polyArea;
        try {
            polyArea = Imgproc.contourArea(polygon);
        } finally {
            polygon.release();
        }
        if (polyArea < 0.14 * src.total()) {
            throw new IllegalArgumentException("Move closer and show all four corner squares");
        }
        return found;
    }

    private static String decodeQr(QRCodeDetector qr, Mat header) {
        String code = qr.detectAndDecode(header);
        if (extractToken(code) != null) {
            return code;
        }
        Mat binary = new Mat();
        Mat adaptive = new Mat();
        Mat scaled = new Mat();
        try {
            Imgproc.threshold(header, binary, 0, 255, Imgproc.THRESH_BINARY | Imgproc.THRESH_OTSU);
            code = qr.detectAndDecode(binary);
            if (extractToken(code) != null) {
                return code;
            }
            Imgproc.adaptiveThreshold(
                    header, adaptive, 255, Imgproc.ADAPTIVE_THRESH_MEAN_C, Imgproc.THRESH_BINARY, 41, 8);
            code = qr.detectAndDecode(adaptive);
            if (extractToken(code) != null) {
                return code;
            }
            Imgproc.resize(header, scaled, new Size(), 2.0, 2.0, Imgproc.INTER_CUBIC);
            code = qr.detectAndDecode(scaled);
            if (extractToken(code) != null) {
                return code;
            }
        } finally {
            binary.release();
            adaptive.release();
            scaled.release();
        }
        return null;
    }

    /**
     * Locates the 4 corner squares, rectifies the page, and returns the decoded JSON QR payload
     * containing the student's name, ID, exam ID, page index, and unique token.
     */
    public String identify(String path) {
        close();
        page = new Mat();
        Mat src = Imgcodecs.imread(path, Imgcodecs.IMREAD_GRAYSCALE);
        MatOfPoint2f dst = new MatOfPoint2f(
                new Point(72, 72),
                new Point(1713, 72),
                new Point(1713, 2454),
                new Point(72, 2454));
        try {
            if (src == null || src.empty()) {
                throw new IllegalArgumentException("Unreadable image");
            }
            Point[] c = corners(src);
            QRCodeDetector qr = new QRCodeDetector();
            for (int i = 0; i < 4; i++) {
                MatOfPoint2f from = new MatOfPoint2f(c[i], c[(i + 1) % 4], c[(i + 2) % 4], c[(i + 3) % 4]);
                Mat transform = Imgproc.getPerspectiveTransform(from, dst);
                Mat header = null;
                try {
                    Imgproc.warpPerspective(src, page, transform, new Size(1785, 2526));
                    header = page.submat(new Rect(1320, 48, 360, 320));
                    String payload = decodeQr(qr, header);
                    String tok = extractToken(payload);
                    if (tok != null) {
                        token = tok;
                        return payload.trim();
                    }
                } finally {
                    from.release();
                    transform.release();
                    if (header != null) header.release();
                }
            }
            throw new IllegalArgumentException("Cannot read student QR code. Retake in good light.");
        } finally {
            if (src != null) src.release();
            dst.release();
            if (token == null) close();
        }
    }

    private Mat binarizePage() {
        Mat blur = new Mat();
        Mat bin = new Mat();
        try {
            Imgproc.GaussianBlur(page, blur, new Size(5, 5), 0);
            int block = (BUBBLE_RADIUS_PX * 6) | 1; // 145px: normalizes uneven shadows without hollowing filled circles
            Imgproc.adaptiveThreshold(
                    blur, bin, 255, Imgproc.ADAPTIVE_THRESH_MEAN_C, Imgproc.THRESH_BINARY_INV, block, 12);
            return bin;
        } finally {
            blur.release();
        }
    }

    private double bubbleFill(Mat binary, int cx, int cy) {
        int r = BUBBLE_RADIUS_PX;
        int inner = Math.max(4, (int) (r * 0.70)); // exclude the printed circle outline
        int y0 = Math.max(0, cy - r);
        int y1 = Math.min(binary.rows(), cy + r + 1);
        int x0 = Math.max(0, cx - r);
        int x1 = Math.min(binary.cols(), cx + r + 1);
        if (y1 <= y0 || x1 <= x0) {
            return 0.0;
        }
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

    /**
     * Reads an MCQ question offline using adaptive-threshold fill ratio.
     * Returns "A".."D" for one clear mark, "" for blank, or "?" for double/ambiguous marks.
     */
    private String choice(Mat binary, int y, int count) {
        int filled = 0;
        int partial = 0;
        int chosen = -1;
        for (int i = 0; i < count; i++) {
            int cy = (y + 15 + i * 30) * 3;
            double ratio = bubbleFill(binary, 189, cy);
            if (ratio >= FILLED_MIN) {
                filled++;
                chosen = i;
            } else if (ratio > EMPTY_MAX) {
                partial++;
            }
        }
        if (filled == 1 && partial == 0) {
            return "ABCD".substring(chosen, chosen + 1);
        }
        if (filled == 0 && partial == 0) {
            return "";
        }
        return "?";
    }

    public List<Map<String, Object>> read(String expectedToken, List<Map<String, Object>> boxes) {
        if (expectedToken == null || !expectedToken.equals(token) || page == null) {
            throw new IllegalArgumentException("Scan changed. Retake page.");
        }
        List<Map<String, Object>> answers = new ArrayList<>();
        Mat binary = null;
        try {
            for (Map<String, Object> b : boxes) {
                int y = ((Number) b.get("y")).intValue();
                int n = ((Number) b.get("choices")).intValue();
                int h = ((Number) b.get("height")).intValue();
                Map<String, Object> a = new HashMap<>();
                a.put("q", b.get("q"));
                if (n > 0) {
                    if (binary == null) {
                        binary = binarizePage();
                    }
                    a.put("mark", choice(binary, y, n));
                }
                int x0 = Math.max(0, Math.min(153, page.cols() - 1));
                int y0 = Math.max(0, Math.min(y * 3 + 3, page.rows() - 1));
                int w = Math.max(1, Math.min(1479, page.cols() - x0));
                int cropH = Math.max(1, Math.min(h * 3 - 6, page.rows() - y0));
                Mat crop = page.submat(new Rect(x0, y0, w, cropH));
                MatOfByte bytes = new MatOfByte();
                try {
                    if (!Imgcodecs.imencode(".jpg", crop, bytes)) {
                        throw new IllegalArgumentException("Cannot save crop");
                    }
                    a.put("crop", bytes.toArray());
                } finally {
                    crop.release();
                    bytes.release();
                }
                answers.add(a);
            }
            return answers;
        } finally {
            if (binary != null) binary.release();
            close();
        }
    }
}
