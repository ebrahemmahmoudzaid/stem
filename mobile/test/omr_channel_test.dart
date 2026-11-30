import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/omr/omr_service.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(NativeOmrProcessor.channel, null));

  test('processSheet passes arguments and parses the native engine output', () async {
    MethodCall? seen;
    messenger.setMockMethodCallHandler(NativeOmrProcessor.channel, (call) async {
      seen = call;
      return {...fixture('sheet_03_multi_partial.json'), 'preview_path': '/x/rect.jpg'};
    });
    final r = await NativeOmrProcessor().process('/x/a.jpg', numQuestions: 20, choicesCount: 4, previewPath: '/x/rect.jpg');
    expect(seen!.method, 'processSheet');
    expect(seen!.arguments, {'path': '/x/a.jpg', 'numQuestions': 20, 'choicesCount': 4, 'previewPath': '/x/rect.jpg'});
    expect(r.questions.length, 20);
    expect(r.studentId.value, '202401');
    expect(r.previewPath, '/x/rect.jpg');
    final q2 = r.questions[1];
    expect(q2.status, 'multiple');
    expect(q2.selected, isNull);
    expect(q2.marked, ['A', 'C']);
  });

  test('engine errors become OmrFailure with the native message', () async {
    messenger.setMockMethodCallHandler(NativeOmrProcessor.channel, (call) async {
      throw PlatformException(code: 'OMR_ERROR', message: 'Could not find the 4 corner markers (found 1).');
    });
    expect(
      () => NativeOmrProcessor().process('/x/a.jpg', numQuestions: 5, choicesCount: 4),
      throwsA(isA<OmrFailure>().having((e) => e.message, 'message', contains('corner markers'))),
    );
  });

  test('missing native engine (non-Android) is reported, not crashed', () async {
    // no handler registered -> MissingPluginException
    expect(() => NativeOmrProcessor().process('/x/a.jpg', numQuestions: 5, choicesCount: 4), throwsA(isA<OmrFailure>()));
    final st = await NativeOmrProcessor().status();
    expect(st['opencv'], false);
  });
}
