import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/screens/splash_screen.dart';

void main() {
  testWidgets('on Windows/desktop the splash explains how to run on Android instead of crashing', (tester) async {
    SplashScreen.isSupportedPlatform = () => false;
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('SmartGrade runs on an Android phone'), findsOneWidget);
    expect(find.textContaining('flutter run -d'), findsOneWidget);
    expect(find.textContaining('databaseFactory'), findsNothing);
  });
}
