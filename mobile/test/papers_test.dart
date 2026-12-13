import 'package:flutter/material.dart';
import 'package:smartgrade/papers/editor.dart';
import 'package:smartgrade/data/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/papers/layout.dart';
import 'package:smartgrade/papers/store.dart';
import 'helpers.dart';

void main() {
  final questions = <RowData>[
    {
      'kind': 'Choice',
      'prompt': 'Which is prime?',
      'options': ['4', '7', '8'],
      'answer': 'B',
      'marks': 2,
      'rubric': []
    },
    {
      'kind': 'Essay',
      'prompt': 'Explain why.',
      'options': [],
      'answer': 'Divisibility',
      'marks': 4,
      'rubric': [
        {'label': 'Reasoning', 'points': 4}
      ],
      'extra': 1
    }
  ];
  test('Version one databases retain students and gain integrated tables',
      () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/old.db';
    final factory = databaseFactoryFfi;
    final db = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              for (final sql in LocalDatabase.schemaV1) {
                await db.execute(sql);
              }
            }));
    await db.insert('students',
        {'student_code': '7', 'full_name': 'Existing', 'created_at': '2026'});
    await db.close();
    final migrated = await LocalDatabase.open(factory: factory, path: path);
    expect((await migrated.query('students')).single['student_code'], '7');
    expect(await migrated.query('papers'), isEmpty);
    await migrated.close();
    dir.deleteSync(recursive: true);
  });
  testWidgets('Teacher can inspect a written question and its rubric offline',
      (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: QuestionEditor('Physics', questions.last)));
    expect(find.text('Explain why.'), findsOneWidget);
    expect(find.text('4 Reasoning'), findsOneWidget);
    expect(find.text('Draft answer & rubric'), findsOneWidget);
  });
  test('PDF has an integrated layout, continuation page and separate key',
      () async {
    final pages = paginate(questions);
    expect(pages.length, 2);
    final pdf = await renderPaper('Number theory', questions, pages, [
      for (int i = 0; i < 2; i++)
        {
          'page': i,
          'full_name': 'Sample',
          'student_code': '007',
          'token': '0123456789abcdef0123456789abcde$i'
        }
    ]);
    expect(ascii.decode(pdf.take(4).toList()), '%PDF');
    if (Platform.environment.containsKey('SG_SAMPLE')) {
      await File(Platform.environment['SG_SAMPLE']!).writeAsBytes(pdf);
    }
    expect(
        (await renderPaper('Number theory', questions, pages, [], key: true))
            .length,
        greaterThan(100));
  });
  test('Out-of-order pages, duplicates, persisted jobs, teacher corrections',
      () async {
    final tmp = Directory.systemTemp.createTempSync();
    final (repo, db) = await openRepo('${tmp.path}/test.db');
    addTearDown(() async {
      await db.close();
      tmp.deleteSync(recursive: true);
    });
    final student = (await repo.createStudent('007', 'Sample')).id;
    final store = PaperStore(db,
        request: (_, body) async => throw const SocketException('offline'));
    final id = await store.publish('Test', 'Mathematics', questions, [student]);
    final paper = (await store.papers()).single;
    final copies = await store.copies(id);
    RowData copy(int i) => {...paper, ...copies[i]};
    RowData answer(int i, int page) => {
          'q': i,
          'crop': Uint8List.fromList([page]),
          if (i == 0) 'mark': 'B'
        };
    await store.record(copy(1), [answer(1, 1)]);
    await store.sync();
    expect(store.error, isNull);
    await expectLater(store.record(copy(1), [answer(1, 1)]), throwsStateError);
    await store.record(copy(0), [answer(0, 0), answer(1, 0)]);
    await store.sync();
    expect(store.error, isNotNull);
    expect(
        jsonDecode((await store.grades(id, student)).single['result'])['score'],
        2);
    int calls = 0;
    final resumed = PaperStore(db, request: (route, body) async {
      calls++;
      expect(body['images'], ['AA==', 'AQ==']);
      expect(body.keys, unorderedEquals(['question', 'images']));
      return {
        'points': [3],
        'estimated': true
      };
    });
    await resumed.sync();
    await resumed.correct(id, student, 1, 4);
    await resumed.sync();
    expect(calls, 1);
    final grade = (await resumed.grades(id, student)).last;
    expect(jsonDecode(grade['result'])['score'], 3);
    expect(grade['correction'], 4);
    expect((await db.query('corrections')).length, 1);
  });
}
