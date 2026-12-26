package com.smartgrade.smartgrade.omr;

import java.util.*;
import org.opencv.core.*;
import org.opencv.imgcodecs.Imgcodecs;
import org.opencv.imgproc.Imgproc;
import org.opencv.objdetect.QRCodeDetector;

/** Coordinates match layout.dart, scaled to three pixels per PDF point. */
public final class PaperReader implements AutoCloseable {
    // Allocated lazily after OpenCVLoader.initLocal() has loaded native libs.
    private Mat page;
    private String token;

    public void close() {
        if (page != null) {
            page.release();
            page = null;
        }
        token = null;
    }

    private static Point[] corners(Mat src) {
        Mat mask = new Mat(), hierarchy = new Mat();
        List<MatOfPoint> contours = new ArrayList<>();
        List<Point> centers = new ArrayList<>();
        try {
            Imgproc.threshold(src, mask, 0, 255, Imgproc.THRESH_BINARY_INV | Imgproc.THRESH_OTSU);
            Imgproc.findContours(mask, contours, hierarchy, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE);
            for (MatOfPoint c : contours) {
                Rect r = Imgproc.boundingRect(c);
                double area = r.area();
                if (area < src.total() * .00008 || area > src.total() * .002 ||
                    r.width > 2*r.height || r.height > 2*r.width ||
                    Imgproc.contourArea(c) < .57 * area) continue;
                Mat roi = mask.submat(r);
                double density = Core.countNonZero(roi)/area;
                roi.release();
                if (density > .56) centers.add(new Point(r.x+r.width*.5,r.y+r.height*.5));
            }
        } finally {
            mask.release();
            hierarchy.release();
            for (Mat c: contours) c.release();
        }
        if (centers.size()<4) throw new IllegalArgumentException("Show all four black squares");
        Point[] found = new Point[4];
        int i=0;
        for (int[] dir : new int[][]{{-1,-1},{1,-1},{1,1},{-1,1}}) {
            found[i++]=Collections.max(centers, Comparator.comparingDouble(p -> dir[0]*p.x+dir[1]*p.y));
        }
        MatOfPoint polygon = new MatOfPoint(found);
        double area;
        try {
            area = Imgproc.contourArea(polygon);
        } finally {
            polygon.release();
        }
        if (area < .18*src.total()) throw new IllegalArgumentException("Move closer and show all four squares");
        return found;
    }

    public String identify(String path) {
        close();
        page = new Mat();
        Mat src = Imgcodecs.imread(path,Imgcodecs.IMREAD_GRAYSCALE);
        MatOfPoint2f dst = new MatOfPoint2f(new Point(72,72),new Point(1713,72),
                                            new Point(1713,2454),new Point(72,2454));
        try {
            if(src == null || src.empty()) throw new IllegalArgumentException("Unreadable image");
            Point[] c = corners(src);
            QRCodeDetector qr = new QRCodeDetector();
            for(int i=0;i<4;i++){
                MatOfPoint2f from=new MatOfPoint2f(c[i],c[(i+1)%4],c[(i+2)%4],c[(i+3)%4]);
                Mat transform=Imgproc.getPerspectiveTransform(from,dst);
                Mat header=null;
                try {
                    Imgproc.warpPerspective(src,page,transform,new Size(1785,2526));
                    header=page.submat(new Rect(1320,60,350,312));
                    String code=qr.detectAndDecode(header);
                    if(code != null && code.matches("[a-f0-9]{32}")){
                        token=code;
                        return code;
                    }
                } finally {
                    from.release();
                    transform.release();
                    if (header != null) header.release();
                }
            }
            throw new IllegalArgumentException("Cannot read page QR. Retake in good light.");
        } finally {
            if (src != null) src.release();
            dst.release();
            if(token==null) close();
        }
    }

    private String choice(int y,int count) {
        String mark="";
        for(int i=0;i<count;i++){
            int cy=(y+15+i*30)*3;
            int ox=Math.max(0,Math.min(149,page.cols()-80));
            int oy=Math.max(0,Math.min(cy-40,page.rows()-80));
            Mat outer=page.submat(new Rect(ox,oy,80,80));
            Mat center=outer.submat(new Rect(27,27,26,26));
            try {
                double darkness=1-Core.mean(center).val[0]/Math.max(1,Core.mean(outer).val[0]);
                if(darkness>.12){
                    if(!mark.isEmpty() || darkness<.33)return "?";
                    mark="ABCD".substring(i,i+1);
                }
            } finally {
                center.release();
                outer.release();
            }
        }
        return mark;
    }

    public List<Map<String,Object>> read(String expected,List<Map<String,Object>> boxes){
        if(expected == null || !expected.equals(token) || page == null)
            throw new IllegalArgumentException("Scan changed. Retake page.");
        List<Map<String,Object>> answers=new ArrayList<>();
        try {
            for(Map<String,Object> b:boxes){
                int y=((Number)b.get("y")).intValue();
                int n=((Number)b.get("choices")).intValue();
                int h=((Number)b.get("height")).intValue();
                Map<String,Object> a=new HashMap<>();
                a.put("q",b.get("q"));
                if(n>0)a.put("mark",choice(y,n));
                int x0=Math.max(0,Math.min(153,page.cols()-1));
                int y0=Math.max(0,Math.min(y*3+3,page.rows()-1));
                int w=Math.max(1,Math.min(1479,page.cols()-x0));
                int cropH=Math.max(1,Math.min(h*3-6,page.rows()-y0));
                Mat crop=page.submat(new Rect(x0,y0,w,cropH));
                MatOfByte bytes=new MatOfByte();
                try {
                    if(!Imgcodecs.imencode(".jpg",crop,bytes))throw new IllegalArgumentException("Cannot save crop");
                    a.put("crop",bytes.toArray());
                } finally { crop.release();bytes.release(); }
                answers.add(a);
            }
            return answers;
        } finally {close();}
    }
}
