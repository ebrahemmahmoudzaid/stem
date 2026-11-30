import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Live link to the backend hardware hub (/ws/hardware?role=client).
/// Receives Raspberry Pi events (PAPER_DETECTED, LIGHT_STATUS, ...) and
/// reconnects automatically. If it is down, scanning still works manually.
class HardwareService extends ChangeNotifier {
  HardwareService(this.baseUrlProvider);

  final String Function() baseUrlProvider;
  WebSocketChannel? _ch;
  StreamSubscription? _sub;
  Timer? _retry;
  bool _disposed = false;

  bool connected = false;
  bool paperPresent = false;
  String light = 'UNKNOWN'; // LOW_LIGHT | NORMAL_LIGHT | UNKNOWN
  bool led = false;
  int devicesOnline = 0;
  Map<String, dynamic>? lastEvent;
  String? lastError;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get events => _events.stream;

  Uri get wsUri {
    final base = Uri.parse(baseUrlProvider());
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/ws/hardware',
      queryParameters: {'role': 'client'},
    );
  }

  Future<void> connect() async {
    await disconnect(notify: false);
    _retry?.cancel();
    try {
      final ch = WebSocketChannel.connect(wsUri);
      _ch = ch;
      await ch.ready.timeout(const Duration(seconds: 6));
      connected = true;
      lastError = null;
      notifyListeners();
      _sub = ch.stream.listen(_onMessage, onDone: _onClosed, onError: (Object e) {
        lastError = e.toString();
        _onClosed();
      });
    } catch (e) {
      lastError = e.toString();
      _onClosed();
    }
  }

  void _onMessage(dynamic raw) {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final ev = m['event'];
    switch (ev) {
      case 'DEVICE_STATUS':
        devicesOnline = (m['connected_devices'] ?? 0) as int;
        for (final d in (m['devices'] as List? ?? [])) {
          final dm = d as Map<String, dynamic>;
          if (dm['connected'] == true) {
            paperPresent = (dm['paper_present'] ?? paperPresent) as bool;
            light = (dm['light'] ?? light) as String;
            led = (dm['led'] ?? led) as bool;
          }
        }
        break;
      case 'PAPER_DETECTED':
        paperPresent = true;
        break;
      case 'PAPER_REMOVED':
        paperPresent = false;
        break;
      case 'LIGHT_STATUS':
        light = (m['status'] ?? light) as String;
        led = (m['led'] ?? led) as bool;
        break;
    }
    lastEvent = m;
    _events.add(m);
    notifyListeners();
  }

  void _onClosed() {
    connected = false;
    devicesOnline = 0;
    if (!_disposed) {
      notifyListeners();
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 5), connect);
    }
  }

  void sendCommand(String cmd) {
    if (_ch != null && connected) _ch!.sink.add(jsonEncode({'command': cmd}));
  }

  Future<void> disconnect({bool notify = true}) async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _ch?.sink.close();
    } catch (_) {}
    _ch = null;
    connected = false;
    if (notify && !_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    disconnect(notify: false);
    _events.close();
    super.dispose();
  }
}
