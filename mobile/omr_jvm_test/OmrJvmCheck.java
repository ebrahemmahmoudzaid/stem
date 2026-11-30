import com.smartgrade.smartgrade.omr.OmrEngine;
import com.smartgrade.smartgrade.omr.OmrException;

import java.util.List;
import java.util.Map;

/**
 * Desktop test harness for the Android OMR engine. Runs the exact same
 * OmrEngine.java on a desktop JVM with OpenCV (org.openpnp:opencv) and prints
 * one JSON object per image: {"path":..., "ok":true, "result":{...}} or
 * {"path":..., "ok":false, "error":"..."}.
 *
 * Usage: java -cp opencv.jar:out OmrJvmCheck <numQuestions> <choices> img1 [img2 ...]
 * Driven by backend/tests/test_android_omr_parity.py.
 */
public class OmrJvmCheck {
    public static void main(String[] args) {
        nu.pattern.OpenCV.loadLocally();
        int n = Integer.parseInt(args[0]);
        int choices = Integer.parseInt(args[1]);
        OmrEngine engine = new OmrEngine();
        for (int i = 2; i < args.length; i++) {
            StringBuilder sb = new StringBuilder("{\"path\":").append(json(args[i]));
            try {
                OmrEngine.Result r = engine.processFile(args[i], n, choices);
                sb.append(",\"ok\":true,\"result\":").append(json(r.toMap()));
            } catch (OmrException e) {
                sb.append(",\"ok\":false,\"error\":").append(json(e.getMessage()));
            }
            System.out.println(sb.append("}"));
        }
    }

    static String json(Object o) {
        if (o == null) return "null";
        if (o instanceof String) {
            return "\"" + ((String) o).replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
        }
        if (o instanceof Number || o instanceof Boolean) return o.toString();
        if (o instanceof Map) {
            StringBuilder sb = new StringBuilder("{");
            boolean first = true;
            for (Map.Entry<?, ?> e : ((Map<?, ?>) o).entrySet()) {
                if (!first) sb.append(",");
                first = false;
                sb.append(json(e.getKey().toString())).append(":").append(json(e.getValue()));
            }
            return sb.append("}").toString();
        }
        if (o instanceof List) {
            StringBuilder sb = new StringBuilder("[");
            boolean first = true;
            for (Object x : (List<?>) o) {
                if (!first) sb.append(",");
                first = false;
                sb.append(json(x));
            }
            return sb.append("]").toString();
        }
        return json(o.toString());
    }
}
