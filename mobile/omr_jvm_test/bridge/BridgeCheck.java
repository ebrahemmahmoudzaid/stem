import io.flutter.plugin.common.*; import java.util.*; import java.util.concurrent.*;
public class BridgeCheck {
  static Object call(String method, Map<String,Object> args) throws Exception {
    CompletableFuture<Object> f = new CompletableFuture<>();
    MethodChannel.last.onMethodCall(new MethodCall(method, args), new MethodChannel.Result() {
      public void success(Object r){ f.complete(r); }
      public void error(String c, String m, Object d){ f.complete("ERROR " + c + ": " + m); }
      public void notImplemented(){ f.complete("NOT_IMPLEMENTED"); } });
    return f.get(30, TimeUnit.SECONDS);
  }
  public static void main(String[] a) throws Exception {
    new com.smartgrade.smartgrade.MainActivity().configureFlutterEngine(new io.flutter.embedding.engine.FlutterEngine());
    System.out.println("status -> " + call("status", null));
    Map<String,Object> args = new HashMap<>();
    args.put("path", a[0]); args.put("numQuestions", 20); args.put("choicesCount", 4); args.put("previewPath", a[1]);
    @SuppressWarnings("unchecked") Map<String,Object> r = (Map<String,Object>) call("processSheet", args);
    List<?> qs = (List<?>) r.get("questions");
    System.out.println("processSheet -> questions=" + qs.size() + " student_id=" + r.get("student_id") + " preview=" + r.get("preview_path") + " elapsed_ms=" + r.get("elapsed_ms"));
    System.out.println("  Q2 = " + qs.get(1));
    args.put("path", "/nonexistent.jpg"); System.out.println("bad image -> " + call("processSheet", args));
    System.out.println("no path -> " + call("processSheet", new HashMap<>()));
    System.out.println("unknown -> " + call("foo", null));
    System.exit(0);
  }
}
