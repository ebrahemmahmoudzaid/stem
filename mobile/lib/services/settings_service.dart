import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pi_connection_manager.dart';

/// Persistent app settings (stored on the device).
class SettingsService extends ChangeNotifier {
  static const _kAuto = 'auto_capture';
  static const _kRes = 'camera_resolution';
  static const _kFlash = 'camera_flash';
  static const _kPiEnabled = 'pi_enabled';
  static const _kPiHost = 'pi_host';
  static const _kPiPort = 'pi_port';
  static const _kPiTimeout = 'pi_timeout_s';
  static const _kSync = 'backend_url'; // optional sync server (future use)

  bool autoCapture = true;
  String cameraResolution = 'high'; // medium | high | veryHigh
  bool flash = false;

  // Raspberry Pi accessory (optional)
  bool piEnabled = false;
  String piHost = '';
  int piPort = 8765;
  int piTimeoutSeconds = 5;

  /// Optional FastAPI server for future sync/backup. Never needed for grading.
  String syncServerUrl = '';

  SharedPreferences? _prefs;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    autoCapture = p.getBool(_kAuto) ?? true;
    cameraResolution = p.getString(_kRes) ?? 'high';
    flash = p.getBool(_kFlash) ?? false;
    piEnabled = p.getBool(_kPiEnabled) ?? false;
    piHost = p.getString(_kPiHost) ?? '';
    piPort = p.getInt(_kPiPort) ?? 8765;
    piTimeoutSeconds = p.getInt(_kPiTimeout) ?? 5;
    syncServerUrl = p.getString(_kSync) ?? '';
    notifyListeners();
  }

  PiConfig get piConfig => PiConfig(
        enabled: piEnabled,
        host: piHost.trim(),
        port: piPort,
        connectTimeout: Duration(seconds: piTimeoutSeconds),
        heartbeatTimeout: Duration(seconds: (piTimeoutSeconds * 3).clamp(10, 60)),
      );

  /// Accepts "192.168.1.50", "192.168.1.50:8765" or "ws://192.168.1.50:8765".
  static (String, int)? parsePiAddress(String raw, {int defaultPort = 8765}) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    s = s.replaceFirst(RegExp(r'^(ws|wss|http|https)://'), '');
    s = s.split('/').first;
    final parts = s.split(':');
    if (parts.first.isEmpty) return null;
    final port = parts.length > 1 ? int.tryParse(parts[1]) : defaultPort;
    if (port == null || port < 1 || port > 65535) return null;
    return (parts.first, port);
  }

  Future<void> setPi({required bool enabled, required String host, required int port, required int timeoutSeconds}) async {
    piEnabled = enabled;
    piHost = host.trim();
    piPort = port;
    piTimeoutSeconds = timeoutSeconds.clamp(1, 60);
    await _prefs?.setBool(_kPiEnabled, piEnabled);
    await _prefs?.setString(_kPiHost, piHost);
    await _prefs?.setInt(_kPiPort, piPort);
    await _prefs?.setInt(_kPiTimeout, piTimeoutSeconds);
    notifyListeners();
  }

  Future<void> setSyncServerUrl(String v) async {
    syncServerUrl = v.trim();
    await _prefs?.setString(_kSync, syncServerUrl);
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
