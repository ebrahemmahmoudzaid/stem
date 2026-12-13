import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/services/app_state.dart';
import 'package:smartgrade/services/pi_connection_manager.dart';
import 'package:smartgrade/widgets/mode_indicator.dart';

import 'helpers.dart';

void main() {
  testWidgets('operating mode indicator shows all three modes', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Column(children: [ModeBanner(), ModeIndicator()]))));
    expect(find.text('Mobile-Only Mode'), findsNWidgets(2));

    final fake = await tester.runAsync(() => FakePi().start());
    await tester.runAsync(() => services.pi.configure(PiConfig(enabled: true, host: '127.0.0.1', port: fake!.port)));
    await tester.pump();
    expect(find.text('Raspberry Pi Connected'), findsNWidgets(2));

    await tester.runAsync(() async {
      await waitFor(() => fake!.sockets.isNotEmpty);
      await fake!.powerOff();
      await waitFor(() => !services.pi.connected);
    });
    await tester.pump();
    expect(find.text('Raspberry Pi Disconnected'), findsNWidgets(2));
    expect(find.textContaining('Mobile-Only Mode active'), findsOneWidget);

    await tester.runAsync(() => services.pi.configure(const PiConfig(enabled: false)));
    await tester.pump();
    expect(find.text('Mobile-Only Mode'), findsNWidgets(2));
  });
}
