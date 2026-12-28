import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/data/database.dart';
import 'package:smartgrade/papers/editor.dart';
import 'package:smartgrade/papers/layout.dart';
import 'package:smartgrade/papers/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

void main() {
  final questions = <RowData>[
    {
      'kind': 'Choice',
      'prompt': 'Which is prime?',
      'options': ['4', '7', '8'],
      'answer': 'B',
      'marks': 2,
      'rubric': <RowData>[],
    },
    {
      'kind': 'Essay',
      'prompt': 'Explain why.',
      'options': <String>[],
      'answer': 'Divisibility',
      'marks': 4,
      'rubric': [
        {'label': 'Reasoning', 'points': 4},
      ],
      'extra': 1,
    },
  ];

  test('Database v2 migrates to v3 preserving grades and dropping corrections', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('sg_mig_');
    final path = '${dir.path}/v2.db';
    final factory = databaseFactoryFfi;
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          await db.execute('''CREATE TABLE students(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            student_code TEXT NOT NULL UNIQUE,
            full_name TEXT NOT NULL,
            created_at TEXT NOT NULL)''');
          await db.execute('CREATE TABLE bank(id INTEGER PRIMARY KEY, subject TEXT NOT NULL, question TEXT NOT NULL)');
          await db.execute('CREATE TABLE papers(id INTEGER PRIMARY KEY, title TEXT NOT NULL, subject TEXT NOT NULL, questions TEXT NOT NULL, layout TEXT NOT NULL)');
          await db.execute('''CREATE TABLE copies(token TEXT PRIMARY KEY, paper INTEGER REFERENCES papers(id),
            student INTEGER REFERENCES students(id) ON DELETE CASCADE, page INTEGER, scanned INTEGER DEFAULT 0,
            UNIQUE(paper,student,page))''');
          await db.execute('''CREATE TABLE responses(token TEXT REFERENCES copies(token) ON DELETE CASCADE,
            q INTEGER, crop BLOB, mark TEXT, PRIMARY KEY(token,q))''');
          await db.execute('''CREATE TABLE grades(paper INTEGER, student INTEGER REFERENCES students(id) ON DELETE CASCADE,
            q INTEGER, result TEXT, correction REAL, PRIMARY KEY(paper,student,q))''');
          await db.execute('''CREATE TABLE corrections(paper INTEGER, student INTEGER REFERENCES students(id) ON DELETE CASCADE,
            q INTEGER, points REAL, changed TEXT)''');
        },
      ),
    );
    final sid = await db.insert('students', {'student_code': '007', 'full_name': 'James', 'created_at': '2026'});
    final pid = await db.insert('papers', {
      'title': 'Legacy Exam',
      'subject': 'Mathematics',
      'questions': jsonEncode(questions),
      'layout': jsonEncode(paginate(questions)),
    });
    await db.insert('copies', {
      'token': '0123456789abcdef0123456789abcde0',
      'paper': pid,
      'student': sid,
      'page': 0,
      'scanned': 1,
    });
    await db.insert('grades', {
      'paper': pid,
      'student': sid,
      'q': 1,
      'result': jsonEncode({'score': 3, 'transcript': 'AI answer'}),
      'correction': 4.0,
    });
    await db.insert('corrections', {
      'paper': pid,
      'student': sid,
      'q': 1,
      'points': 4.0,
      'changed': '2026',
    });
    await db.close();

    final migrated = await LocalDatabase.open(factory: factory, path: path);
    expect((await migrated.query('students')).single['student_code'], '007');
    final gradeRow = (await migrated.query('grades')).single;
    expect(gradeRow.containsKey('correction'), isFalse);
    expect(jsonDecode(gradeRow['result'] as String)['score'], 3);
    final tables = await migrated.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
    expect(tables.map((t) => t['name']), isNot(contains('corrections')));
    await migrated.close();
    dir.deleteSync(recursive: true);
  });

  testWidgets('Teacher can inspect an English essay question and its rubric offline', (tester) async {
    await tester.pumpWidget(MaterialApp(home: QuestionEditor('Physics', questions.last)));
    expect(find.text('Explain why.'), findsOneWidget);
    expect(find.text('4 Reasoning'), findsOneWidget);
    expect(find.text('Draft answer & rubric'), findsOneWidget);
  });

  test('QR payload embeds student name & ID and rejects tampered payloads', () {
    final raw = encodePageQr(
      paperId: 7,
      page: 1,
      studentCode: '202401',
      fullName: 'Sara Ahmed',
      token: '0123456789abcdef0123456789abcdef',
    );
    final parsed = parsePageQr(raw);
    expect(parsed['v'], 1);
    expect(parsed['p'], 7);
    expect(parsed['pg'], 1);
    expect(parsed['id'], '202401');
    expect(parsed['name'], 'Sara Ahmed');
    expect(parsed['t'], '0123456789abcdef0123456789abcdef');
    expect(() => parsePageQr('not-json'), throwsFormatException);
    expect(() => parsePageQr('{"v":1,"p":1,"pg":0,"id":"","name":"X","t":"bad"}'), throwsFormatException);
  });

  test('All 3 PDF export options work (single student, class PDF, batch folder + ZIP)', () async {
    final pages = paginate(questions);
    expect(pages.length, 2);
    final copies = <RowData>[
      for (int i = 0; i < 2; i++)
        {
          'paper': 7,
          'student': 1,
          'page': i,
          'full_name': 'Sample Student',
          'student_code': '007',
          'token': '0123456789abcdef0123456789abcde$i',
        },
      for (int i = 0; i < 2; i++)
        {
          'paper': 7,
          'student': 2,
          'page': i,
          'full_name': 'Alice Smith',
          'student_code': '008',
          'token': 'fedcba9876543210fedcba987654321$i',
        },
    ];

    // 1. Single student PDF (also exported to SG_SAMPLE for PaperReader check)
    final single = await renderStudentPaper(
      'Number theory',
      questions,
      pages,
      copies.where((c) => c['student'] == 1).toList(),
    );
    expect(single.filename, '007_Sample_Student_Number_theory.pdf');
    expect(ascii.decode(single.bytes.take(4).toList()), '%PDF');
    if (Platform.environment.containsKey('SG_SAMPLE')) {
      await File(Platform.environment['SG_SAMPLE']!).writeAsBytes(single.bytes);
    }

    // 2. Combined class PDF + separate answer key PDF
    final classPdf = await renderPaper('Number theory', questions, pages, copies);
    expect(ascii.decode(classPdf.take(4).toList()), '%PDF');
    final keyPdf = await renderPaper('Number theory', questions, pages, [], key: true);
    expect(keyPdf.length, greaterThan(100));

    // 3. Batch per-student export folder + ZIP archive
    final tmp = Directory.systemTemp.createTempSync('sg_export_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final batch = await exportAllStudentPdfs(
      paperId: 7,
      title: 'Number theory',
      questions: questions,
      pages: pages,
      allCopies: copies,
      rootDir: tmp,
    );
    expect(batch.pdfFiles.length, 2);
    expect(batch.zipFile.existsSync(), isTrue);
    final zipBytes = batch.zipFile.readAsBytesSync();
    expect(zipBytes.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]); // PK\x03\x04 ZIP magic
  });

  test('Multi-page scan, offline MCQ review, AI-only essay grading & sync resilience', () async {
    final tmp = Directory.systemTemp.createTempSync('sg_papers_');
    final (repo, db) = await openRepo('${tmp.path}/test.db');
    addTearDown(() async {
      await db.close();
      tmp.deleteSync(recursive: true);
    });
    final student = (await repo.createStudent('007', 'Sample Student')).id;

    // Unconfigured AI should be a silent no-op without setting an error.
    final unconfigured = PaperStore(db, isConfigured: () async => false);
    final id = await unconfigured.publish('Test', 'Mathematics', questions, [student]);
    final paper = (await unconfigured.paperById(id))!;
    final copies = await unconfigured.copies(id);
    RowData copy(int i) => {...paper, ...copies[i]};
    RowData answer(int i, int page, {String? mark}) => {
          'q': i,
          'crop': Uint8List.fromList([page]),
          if (mark != null) 'mark': mark,
        };

    // Scan page 2 before page 1 (out-of-order multipage), then reject duplicate.
    await unconfigured.record(copy(1), [answer(1, 1)]);
    await unconfigured.sync();
    expect(unconfigured.error, isNull);
    await expectLater(unconfigured.record(copy(1), [answer(1, 1)]), throwsStateError);

    // Scan page 1 with a double/ambiguous MCQ mark -> scored 0 and flagged for review.
    final flaggedCount = await unconfigured.record(
      copy(0),
      [answer(0, 0, mark: '?'), answer(1, 0)],
    );
    expect(flaggedCount, 1);
    final mcqGrade = jsonDecode((await unconfigured.grades(id, student)).single['result'] as String);
    expect(mcqGrade['score'], 0);
    expect(mcqGrade['needs_review'], isTrue);

    // Unconfigured sync stays silent.
    await unconfigured.sync();
    expect(unconfigured.error, isNull);

    // Offline SocketException stops queue early and records error.
    var offlineCalls = 0;
    final offlineStore = PaperStore(
      db,
      request: (_, body) async {
        offlineCalls++;
        throw const SocketException('offline');
      },
    );
    await offlineStore.sync();
    expect(offlineCalls, 1);
    expect(offlineStore.error, isNotNull);

    // Remote AI succeeds -> authoritative essay grade stored directly, NO teacher review allowed on essays.
    var aiCalls = 0;
    final onlineStore = PaperStore(
      db,
      request: (route, body) async {
        aiCalls++;
        expect(body['images'], ['AA==', 'AQ==']); // page 0 then page 1 ordered
        expect(body.keys, unorderedEquals(['question', 'images']));
        return {
          'transcript': 'Prime numbers have two divisors.',
          'points': [3],
          'explanation': 'Mostly complete',
          'model': 'gpt-vision',
        };
      },
    );
    await onlineStore.sync();
    await onlineStore.sync(); // idempotent
    expect(aiCalls, 1);

    final essayGrade = jsonDecode((await onlineStore.grades(id, student)).last['result'] as String);
    expect(essayGrade['source'], 'ai');
    expect(essayGrade['score'], 3);
    expect(essayGrade['needs_review'], isFalse);

    // Essays strictly reject teacher review/override.
    await expectLater(onlineStore.resolveMcqReview(id, student, 1, 'A'), throwsStateError);

    // Ambiguous MCQ CAN be resolved once, then rejects further review.
    await onlineStore.resolveMcqReview(id, student, 0, 'B');
    final resolvedMcq = jsonDecode((await onlineStore.grades(id, student)).first['result'] as String);
    expect(resolvedMcq['score'], 2);
    expect(resolvedMcq['needs_review'], isFalse);
    await expectLater(onlineStore.resolveMcqReview(id, student, 0, 'A'), throwsStateError);

    // Delete paper cascades copies, responses, and grades.
    await onlineStore.deletePaper(id);
    expect(await onlineStore.papers(), isEmpty);
    expect(await db.query('copies'), isEmpty);
    expect(await db.query('grades'), isEmpty);
  });
}
