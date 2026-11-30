import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent app settings. The backend URL MUST be the Windows PC's LAN IP
/// (e.g. http://192.168.1.10:8000) - `localhost` on a phone is the phone.
class SettingsService extends ChangeNotifier {
  static const _kUrl = 'backend_url';
  static const _kAuto = 'auto_capture';
  static const _kRes = 'camera_resolution';
  static const _kFlash = 'camera_flash';
  static const defaultUrl = 'http://192.168.1.10:8000';

  String backendUrl = defaultUrl;
  bool autoCapture = true;
  String cameraResolution = 'high'; // medium | high | veryHigh
  bool flash = false;
  bool configured = false;
  SharedPreferences? _prefs;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    configured = p.containsKey(_kUrl);
    backendUrl = p.getString(_kUrl) ?? defaultUrl;
    autoCapture = p.getBool(_kAuto) ?? true;
    cameraResolution = p.getString(_kRes) ?? 'high';
    flash = p.getBool(_kFlash) ?? false;
    notifyListeners();
  }

  static String normalizeUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return defaultUrl;
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'http://$u';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    final uri = Uri.tryParse(u);
    if (uri != null && uri.hasPort == false && uri.scheme == 'http') u = '$u:8000';
    return u;
  }

  Future<void> setBackendUrl(String url) async {
    backendUrl = normalizeUrl(url);
    configured = true;
    await _prefs?.setString(_kUrl, backendUrl);
    notifyListeners();
  }

  Future<void> setAutoCapture(bool v) async {
    autoCapture = v;
    await _prefs?.setBool(_kAuto, v);
    notifyListeners();
  }

  Future<void> setCameraResolution(String v) async {
    cameraResolution = v;
    await _prefs?.setString(_kRes, v);
    notifyListeners();
  }

  Future<void> setFlash(bool v) async {
    flash = v;
    await _prefs?.setBool(_kFlash, v);
    notifyListeners();
  }
}
