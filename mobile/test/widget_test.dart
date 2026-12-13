import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/main.dart';

void main() {
  testWidgets('SmartGrade launches the application shell', (tester) async {
    await tester.pumpWidget(const SmartGradeApp());
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'SmartGrade');
    await tester.pump(const Duration(seconds: 3));
  });
}
