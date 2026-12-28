import 'dart:convert';
import 'dart:io';

import 'package:smartgrade/data/database.dart';
import 'package:smartgrade/data/repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens the app's real SQLite schema on a file-backed database (sqflite FFI on desktop).
Future<(LocalRepository, Database)> openRepo(String path) async {
  sqfliteFfiInit();
  final db = await LocalDatabase.open(factory: databaseFactoryFfi, path: path);
  return (LocalRepository(db), db);
}

/// A stand-in Raspberry Pi: a real local WebSocket server speaking the
/// SmartGrade event contract. Can answer PINGs, go silent or drop the link.
class FakePi {
  late HttpServer _server;
  final sockets = <WebSocket>[];
  final commands = <String>[];
  bool answerPings = true;

  int get port => _server.port;

  Future<FakePi> start({int port = 0}) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      sockets.add(ws);
      ws.add(jsonEncode({
        'event': 'HEARTBEAT',
        'device_id': 'FAKE_PI',
        'paper_present': false,
        'led': false,
      }));
      ws.listen((raw) {
        final cmd = (jsonDecode(raw as String) as Map)['command'] as String;
        commands.add(cmd);
        if (cmd == 'PING' && answerPings && ws.closeCode == null) {
          try {
            ws.add(jsonEncode({'event': 'HEARTBEAT', 'device_id': 'FAKE_PI'}));
          } catch (_) {} // closing concurrently
        }
      }, onDone: () => sockets.remove(ws));
    });
    return this;
  }

  void send(Map<String, dynamic> ev) {
    for (final ws in sockets.where((w) => w.closeCode == null)) {
      ws.add(jsonEncode({
        'device_id': 'FAKE_PI',
        'timestamp': DateTime.now().toIso8601String(),
        ...ev,
      }));
    }
  }

  /// Pi loses power: listener gone, open connections dropped.
  Future<void> powerOff() async {
    for (final ws in [...sockets]) {
      await ws.close();
    }
    await _server.close(force: true);
  }
}

Future<void> waitFor(bool Function() cond, {Duration timeout = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) {
      throw StateError('condition not met within $timeout');
    }
    await Future.delayed(const Duration(milliseconds: 20));
  }
}
