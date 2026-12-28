import io.flutter.plugin.common.*;
import java.util.*;
import java.util.concurrent.*;

public class BridgeCheck {
  static Object call(String method, Map<String, Object> args) throws Exception {
    CompletableFuture<Object> f = new CompletableFuture<>();
    MethodChannel.last.onMethodCall(new MethodCall(method, args), new MethodChannel.Result() {
      public void success(Object r) { f.complete(r); }
      public void error(String c, String m, Object d) { f.complete("ERROR " + c + ": " + m); }
      public void notImplemented() { f.complete("NOT_IMPLEMENTED"); }
    });
    return f.get(30, TimeUnit.SECONDS);
  }

  public static void main(String[] a) throws Exception {
    // Must succeed before OpenCVLoader.initLocal() runs (regression check for PaperReader crash).
    com.smartgrade.smartgrade.MainActivity activity = new com.smartgrade.smartgrade.MainActivity();
    System.out.println("ctor=ok");
    activity.configureFlutterEngine(new io.flutter.embedding.engine.FlutterEngine());
    System.out.println("status -> " + call("status", null));
    System.out.println("identify no path -> " + call("identifyPaper", new HashMap<>()));
    Map<String, Object> badPaper = new HashMap<>();
    badPaper.put("path", "/nonexistent.jpg");
    System.out.println("identify bad image -> " + call("identifyPaper", badPaper));
    System.out.println("read no args -> " + call("readPaper", new HashMap<>()));
    System.out.println("closePaper -> " + call("closePaper", null));
    System.out.println("unknown -> " + call("foo", null));
    System.exit(0);
  }
}
