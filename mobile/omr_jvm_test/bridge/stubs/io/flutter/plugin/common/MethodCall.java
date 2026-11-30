package io.flutter.plugin.common; import java.util.Map;
public final class MethodCall { public final String method; public final Object arguments;
  public MethodCall(String m, Object a){ method=m; arguments=a; }
  @SuppressWarnings("unchecked") public <T> T argument(String key){ return arguments==null?null:(T)((Map<String,Object>)arguments).get(key); } }
