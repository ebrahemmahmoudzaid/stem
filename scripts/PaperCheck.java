import com.smartgrade.smartgrade.omr.PaperReader;
import java.util.*;

public class PaperCheck {
    private static final String TOKEN = "0123456789abcdef0123456789abcde0";

    public static void main(String[] args) {
        nu.pattern.OpenCV.loadLocally();
        try (PaperReader reader = new PaperReader()) {
            for (String file : args) {
                String payload = reader.identify(file);
                if (!payload.contains("\"v\":1")
                        || !payload.contains("\"p\":7")
                        || !payload.contains("\"pg\":0")
                        || !payload.contains("\"id\":\"007\"")
                        || !payload.contains("\"name\":\"Sample Student\"")
                        || !payload.contains("\"t\":\"" + TOKEN + "\"")) {
                    throw new AssertionError("Wrong QR payload for " + file + ": " + payload);
                }
                var result = reader.read(TOKEN, List.of(
                    Map.of("q", 0, "y", 156, "height", 90, "choices", 3),
                    Map.of("q", 1, "y", 296, "height", 440, "choices", 0)));
                String expected = file.contains("double") ? "?" : file.contains("blank") ? "" : "B";
                if (!expected.equals(result.get(0).get("mark")) ||
                        ((byte[]) result.get(1).get("crop")).length < 1000) {
                    throw new AssertionError(file + " " + result);
                }
                System.out.println("OK " + file + " -> mark=" + result.get(0).get("mark"));
            }
        }
    }
}
