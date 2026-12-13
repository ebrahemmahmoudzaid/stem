import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/services/pi_connection_manager.dart';

import 'helpers.dart';

PiConfig cfg(int port,
        {Duration timeout = const Duration(milliseconds: 800),
        Duration heartbeat = const Duration(seconds: 3),
        Duration retry = const Duration(milliseconds: 300),
        Duration ping = const Duration(milliseconds: 200)}) =>
    PiConfig(
        enabled: true,
        host: '127.0.0.1',
        port: port,
        connectTimeout: timeout,
        heartbeatTimeout: heartbeat,
        retryInterval: retry,
        pingInterval: ping);

Future<int> freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final p = s.port;
  await s.close();
  return p;
}

void main() {
  test('Pi disabled -> Mobile-Only Mode, no connection attempted', () async {
    final pi = PiConnectionManager();
    await pi.configure(const PiConfig(enabled: false, host: '127.0.0.1'));
    expect(pi.mode, OperatingMode.mobileOnly);
    expect(pi.connectAttempts, 0);
    expect(pi.sendCommand('LED_ON'), isFalse); // ignored safely
    pi.dispose();
  });

  test('SCENARIO 1: Pi connected - events arrive, commands reach the Pi', () async {
    final fake = await FakePi().start();
    final pi = PiConnectionManager();
    final events = <Map<String, dynamic>>[];
    pi.events.listen(events.add);
    await pi.configure(cfg(fake.port));
    expect(pi.mode, OperatingMode.piConnected);
    expect(pi.connected, isTrue);
    await waitFor(() => fake.sockets.isNotEmpty);
    fake.send({'event': 'PAPER_DETECTED', 'distance_cm': 8.0});
    await waitFor(() => fake.sockets.isNotEmpty);
    fake.send({'event': 'LIGHT_STATUS', 'status': 'LOW_LIGHT', 'led': true});
    await waitFor(() => events.length >= 2);
    expect(events.map((e) => e['event']), ['PAPER_DETECTED', 'LIGHT_STATUS']);
    expect(pi.paperPresent, isTrue);
    expect([pi.light, pi.led, pi.deviceId], ['LOW_LIGHT', true, 'FAKE_PI']);
    expect(pi.sendCommand('LED_OFF'), isTrue);
    await waitFor(() => fake.commands.contains('LED_OFF'));
    pi.dispose();
    await fake.powerOff();
  });

  test('SCENARIO 4: Pi not answering within the timeout -> disconnected = Mobile-Only Mode', () async {
    // Accepts TCP but never completes the WebSocket handshake (hung Pi).
    final hung = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final held = <Socket>[];
    hung.listen(held.add);
    final pi = PiConnectionManager();
    final sw = Stopwatch()..start();
    await pi.configure(cfg(hung.port, timeout: const Duration(milliseconds: 600), retry: const Duration(seconds: 30)));
    sw.stop();
    expect(pi.state, PiLinkState.disconnected);
    expect(pi.mode, OperatingMode.piDisconnected);
    expect(pi.lastError, contains('did not answer'));
    expect(sw.elapsedMilliseconds, inInclusiveRange(550, 3000));
    pi.dispose();
    for (final s in held) {
      s.destroy();
    }
    await hung.close();
  });

  test('Pi powered off (connection refused) -> disconnected without throwing', () async {
    final pi = PiConnectionManager();
    await pi.configure(cfg(await freePort(), timeout: const Duration(seconds: 5), retry: const Duration(seconds: 30)));
    expect(pi.mode, OperatingMode.piDisconnected);
    expect(pi.lastError, contains('Cannot reach'));
    pi.dispose();
  });

  test('Pi drops the connection -> disconnected, then auto-reconnects when it is back', () async {
    final fake = await FakePi().start();
    final port = fake.port;
    final pi = PiConnectionManager();
    await pi.configure(cfg(port));
    await waitFor(() => fake.sockets.isNotEmpty);
    fake.send({'event': 'PAPER_DETECTED'});
    await waitFor(() => pi.paperPresent);
    await fake.powerOff();
    await waitFor(() => pi.state != PiLinkState.connected);
    expect(pi.mode, OperatingMode.piDisconnected);
    expect(pi.paperPresent, isFalse, reason: 'stale paper state must be cleared');
    final back = await FakePi().start(port: port); // Pi powered on again
    await waitFor(() => pi.connected, timeout: const Duration(seconds: 5));
    expect(pi.connectAttempts, greaterThan(1));
    pi.dispose();
    await back.powerOff();
  });

  test('silent Pi (no heartbeat) is detected as disconnected', () async {
    final fake = await FakePi().start();
    fake.answerPings = false;
    final pi = PiConnectionManager();
    await pi.configure(cfg(fake.port, heartbeat: const Duration(milliseconds: 400), retry: const Duration(seconds: 30)));
    expect(pi.connected, isTrue);
    await waitFor(() => pi.state == PiLinkState.disconnected, timeout: const Duration(seconds: 3));
    expect(pi.lastError, contains('No heartbeat'));
    pi.dispose();
    await fake.powerOff();
  });
}
