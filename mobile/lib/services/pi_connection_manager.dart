import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// What the user sees in the operating-mode indicator.
enum OperatingMode {
  /// Raspberry Pi turned off in settings: phone camera only.
  mobileOnly,

  /// Raspberry Pi reachable: paper / light events arrive.
  piConnected,

  /// Raspberry Pi enabled but unreachable: app automatically works in
  /// Mobile-Only Mode and keeps retrying in the background.
  piDisconnected,
}

enum PiLinkState { disabled, connecting, connected, disconnected }

class PiConfig {
  final bool enabled;
  final String host;
  final int port;
  final Duration connectTimeout;

  /// No message (heartbeat/event) for this long => link considered dead.
  final Duration heartbeatTimeout;
  final Duration retryInterval;
  final Duration pingInterval;

  const PiConfig({
    this.enabled = false,
    this.host = '',
    this.port = 8765,
    this.connectTimeout = const Duration(seconds: 5),
    this.heartbeatTimeout = const Duration(seconds: 15),
    this.retryInterval = const Duration(seconds: 10),
    this.pingInterval = const Duration(seconds: 5),
  });

  Uri get uri => Uri(scheme: 'ws', host: host, port: port, path: '/', queryParameters: {'role': 'app'});
}

/// Optional link to the Raspberry Pi accessory.
///
/// The Pi only reports paper presence and light level; nothing in the app
/// depends on it. Every failure (timeout, refused, dropped, silent) ends in
/// [PiLinkState.disconnected] => [OperatingMode.piDisconnected], which the
/// app treats exactly like Mobile-Only Mode. It never throws to callers.
class PiConnectionManager extends ChangeNotifier {
  PiConnectionManager({PiConfig config = const PiConfig()}) : _config = config;

  PiConfig _config;
  PiConfig get config => _config;

  WebSocket? _ws;
  StreamSubscription? _sub;
  Timer? _retry, _watchdog, _ping;
  DateTime _lastMessage = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;
  int _generation = 0; // invalidates callbacks from older connections

  PiLinkState state = PiLinkState.disabled;
  String? lastError;
  String? deviceId;
  bool paperPresent = false;
  String light = 'UNKNOWN'; // LOW_LIGHT | NORMAL_LIGHT | UNKNOWN
  bool led = false;
  Map<String, dynamic>? lastEvent;
  int connectAttempts = 0;

  final _events = StreamController<Map<String, dynamic>>.broadcast();

  /// Pi events (PAPER_DETECTED, PAPER_REMOVED, LIGHT_STATUS, ...).
  Stream<Map<String, dynamic>> get events => _events.stream;

  bool get connected => state == PiLinkState.connected;

  OperatingMode get mode => switch (state) {
        PiLinkState.disabled => OperatingMode.mobileOnly,
        PiLinkState.connected => OperatingMode.piConnected,
        _ => OperatingMode.piDisconnected,
      };

  /// Apply new settings and (re)connect if enabled.
  Future<void> configure(PiConfig config) async {
    final gen = ++_generation;
    _config = config;
    await _teardown();
    if (_disposed || gen != _generation) return;
    if (!config.enabled || config.host.trim().isEmpty) {
      _set(PiLinkState.disabled);
      return;
    }
    await connect();
  }

  /// One connection attempt; on failure schedules a retry. Never throws.
  Future<void> connect() async {
    if (_disposed || !_config.enabled || _config.host.trim().isEmpty) return;
    final gen = ++_generation;
    await _teardown();
    if (_disposed || gen != _generation) return;
    connectAttempts++;
    _set(PiLinkState.connecting);
    try {
      final ws = await WebSocket.connect(_config.uri.toString()).timeout(_config.connectTimeout);
      if (gen != _generation || _disposed) {
        await ws.close();
        return;
      }
      _ws = ws;
      _lastMessage = DateTime.now();
      lastError = null;
      _set(PiLinkState.connected);
      _sub = ws.listen((raw) => _onMessage(gen, raw),
          onDone: () => _lost(gen, 'Raspberry Pi closed the connection'),
          onError: (Object e) => _lost(gen, 'Connection error: $e'),
          cancelOnError: true);
      _watchdog = Timer.periodic(_tick, (_) {
        if (DateTime.now().difference(_lastMessage) > _config.heartbeatTimeout) {
          _lost(gen, 'No heartbeat from Raspberry Pi for ${_config.heartbeatTimeout.inSeconds}s');
        }
      });
      _ping = Timer.periodic(_config.pingInterval, (_) => sendCommand('PING'));
      sendCommand('PING');
    } on TimeoutException {
      if (gen == _generation) _lost(gen, 'Raspberry Pi did not answer within ${_config.connectTimeout.inSeconds}s');
    } catch (e) {
      if (gen == _generation) _lost(gen, 'Cannot reach Raspberry Pi at ${_config.host}:${_config.port}');
    }
  }

  Duration get _tick {
    final ms = (_config.heartbeatTimeout.inMilliseconds / 5).clamp(20, 1000).toInt();
    return Duration(milliseconds: ms);
  }

  void _onMessage(int gen, dynamic raw) {
    if (gen != _generation) return;
    _lastMessage = DateTime.now();
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    deviceId = (m['device_id'] as String?) ?? deviceId;
    switch (m['event']) {
      case 'PAPER_DETECTED':
        paperPresent = true;
        break;
      case 'PAPER_REMOVED':
        paperPresent = false;
        break;
      case 'LIGHT_STATUS':
        light = (m['status'] as String?) ?? light;
        led = (m['led'] as bool?) ?? led;
        break;
      case 'HEARTBEAT':
        paperPresent = (m['paper_present'] as bool?) ?? paperPresent;
        led = (m['led'] as bool?) ?? led;
        if (m['light'] is String) light = m['light'] as String;
        break;
    }
    lastEvent = m;
    if (!_events.isClosed && m['event'] != 'HEARTBEAT') _events.add(m);
    _notify();
  }

  void _lost(int gen, String reason) {
    if (gen != _generation || _disposed) return;
    _generation++; // ignore any further callbacks of this connection
    lastError = reason;
    _teardown();
    paperPresent = false;
    _set(PiLinkState.disconnected);
    _retry?.cancel();
    _retry = Timer(_config.retryInterval, connect);
  }

  /// Send LED_ON / LED_OFF / LED_AUTO / PING. Silently ignored when offline.
  bool sendCommand(String cmd) {
    final ws = _ws;
    if (ws == null || state != PiLinkState.connected) return false;
    try {
      ws.add(jsonEncode({'command': cmd}));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _teardown() async {
    paperPresent = false;
    light = 'UNKNOWN';
    led = false;
    deviceId = null;
    lastEvent = null;
    _retry?.cancel();
    _watchdog?.cancel();
    _ping?.cancel();
    final sub = _sub, ws = _ws;
    _sub = null;
    _ws = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await ws?.close();
    } catch (_) {}
  }

  void _set(PiLinkState s) {
    state = s;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _teardown();
    _events.close();
    super.dispose();
  }
}
