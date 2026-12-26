import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/services/pi_connection_manager.dart';
import 'helpers.dart';

void main() {
  final python = Platform.environment['SMARTGRADE_PI_PYTHON'];
  test('Flutter connects to the actual Raspberry Pi controller loop', () async {
    final server =
        await Process.start(python!, ['-u', '../scripts/pi_loopback.py']);
    final pi = PiConnectionManager();
    final port = Completer<int>();
    final log = <String>[];
    final events = <String>[];
    server.stderr.transform(utf8.decoder).listen(log.add);
    server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      log.add(line);
      final match = RegExp(r'ws://127[.]0[.]0[.]1:([0-9]+)/').firstMatch(line);
      if (match != null && !port.isCompleted) {
        port.complete(int.parse(match[1]!));
      }
    });
    final subscription =
        pi.events.listen((e) => events.add(e['event'] as String));
    try {
      final number = await port.future.timeout(const Duration(seconds: 10),
          onTimeout: () => throw StateError(log.join('\n')));
      await pi.configure(PiConfig(
          enabled: true,
          host: '127.0.0.1',
          port: number,
          retryInterval: const Duration(seconds: 30)));
      await waitFor(
          () => pi.deviceId == 'test-station' && pi.light == 'NORMAL_LIGHT');
      await waitFor(() => log.contains('[command] PING'));
      server.stdin.writeln('insert');
      await waitFor(() => pi.paperPresent && events.contains('PAPER_DETECTED'));
      server.stdin.writeln('dark');
      await waitFor(
          () => pi.led && pi.light == 'LOW_LIGHT' && log.contains('output 1'));
      expect(pi.sendCommand('LED_OFF'), isTrue);
      await waitFor(
          () => !pi.led && log.where((s) => s == 'output 0').length >= 2);
      expect(pi.sendCommand('LED_AUTO'), isTrue);
      await waitFor(
          () => pi.led && log.where((s) => s == 'output 1').length >= 2);
      server.stdin.writeln('remove');
      await waitFor(() => !pi.paperPresent && events.contains('PAPER_REMOVED'));
      expect(events.where((e) => e == 'PAPER_DETECTED'), hasLength(1));
      server.stdin.writeln('stop');
      expect(await server.exitCode.timeout(const Duration(seconds: 5)), 0);
      await waitFor(() => !pi.connected && log.contains('cleaned'));
      expect(pi.led, isFalse);
      expect(pi.light, 'UNKNOWN');
    } finally {
      pi.dispose();
      await subscription.cancel();
      server.kill();
    }
  },
      skip: python == null
          ? 'Set SMARTGRADE_PI_PYTHON to a Python with websockets installed'
          : false);
}
