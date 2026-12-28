import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/data/repository.dart';
import 'package:smartgrade/papers/layout.dart';
import 'package:smartgrade/papers/store.dart';

import 'helpers.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('sg_repo_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('students CRUD, validation, search', () async {
    final (repo, db) = await openRepo('${tmp.path}/a.db');
    final s = await repo.createStudent(' S100 ', '  Omar Ali ');
    expect(s.fullName, 'Omar Ali');
    expect(s.studentCode, 'S100');
    await expectLater(repo.createStudent('S100', 'Dup'), throwsA(isA<RepoException>()));
    await expectLater(repo.createStudent('bad code!', 'x'), throwsA(isA<RepoException>()));
    expect((await repo.students(search: 'omar')).single.id, s.id);
    await repo.updateStudent(s.id, 'S100', 'Omar A. Ali');
    expect((await repo.studentById(s.id))!.fullName, 'Omar A. Ali');
    await repo.deleteStudent(s.id);
    expect(await repo.studentById(s.id), isNull);
    await db.close();
  });

  test('student history, performance analytics, MCQ review queue & persistence across restart', () async {
    final path = '${tmp.path}/persist.db';
    var (repo, db) = await openRepo(path);
    final st = await repo.createStudent('202401', 'Sara Ahmed');
    final questions = <RowData>[
      {
        'kind': 'Choice',
        'prompt': 'What is 2 + 2?',
        'options': ['3', '4', '5'],
        'answer': 'B',
        'marks': 2,
        'rubric': <RowData>[],
      },
      {
        'kind': 'Choice',
        'prompt': 'Which is even?',
        'options': ['3', '6'],
        'answer': 'B',
        'marks': 2,
        'rubric': <RowData>[],
      },
      {
        'kind': 'Essay',
        'prompt': 'Explain prime numbers.',
        'options': <String>[],
        'answer': 'Only divisible by 1 and itself.',
        'marks': 6,
        'rubric': [
          {'label': 'Definition', 'points': 6},
        ],
        'extra': 0,
      },
    ];
    final store = PaperStore(
      db,
      request: (route, body) async => {
        'transcript': 'Divisible only by 1 and itself',
        'points': [5],
        'explanation': 'Clear explanation',
        'model': 'test-ai',
      },
    );
    final paperId = await store.publish('Unit 1 Quiz', 'Mathematics', questions, [st.id]);
    final paper = (await store.paperById(paperId))!;
    final copyRows = await store.copies(paperId);
    expect(copyRows.length, 2); // 2 MCQs on page 1, Essay on page 2

    // Page 1: Q0 correct (2/2), Q1 double/ambiguous mark (0/2, needs_review).
    await store.record({...paper, ...copyRows[0]}, [
      {'q': 0, 'crop': Uint8List.fromList([1]), 'mark': 'B'},
      {'q': 1, 'crop': Uint8List.fromList([2]), 'mark': '?'},
    ]);
    // Page 2: Q2 essay (queued for AI once all pages are scanned).
    await store.record({...paper, ...copyRows[1]}, [
      {'q': 2, 'crop': Uint8List.fromList([3])},
    ]);
    await store.sync();
    await db.close(); // simulate app restart

    (repo, db) = await openRepo(path);
    final reopenedStore = PaperStore(db);
    final pendingMcqs = await repo.pendingMcqReviews();
    expect(pendingMcqs.length, 1);
    expect(pendingMcqs.single.questionIndex, 1);

    final statsBefore = await repo.stats();
    expect(statsBefore.totalStudents, 1);
    expect(statsBefore.totalExams, 1);
    expect(statsBefore.pendingMcqReview, 1);
    expect(statsBefore.pendingAi, 0);

    // Resolve double/ambiguous MCQ -> B (correct, +2 marks); essays stay AI-only.
    await reopenedStore.resolveMcqReview(paperId, st.id, 1, 'B');
    expect(await repo.pendingMcqReviews(), isEmpty);

    final perf = await repo.studentPerformance(st.id);
    expect(perf.assignedExams, 1);
    expect(perf.completedExams, 1);
    expect(perf.overallAverage, 90.0); // (2 + 2 + 5) / 10 = 90%
    expect(perf.mcqAverage, 100.0); // 4 / 4
    expect(perf.essayAverage, 83.33); // 5 / 6
    expect(perf.subjects.single.subject, 'Mathematics');
    expect(perf.history.single.status, 'complete');

    final summaries = await repo.studentSummaries();
    expect(summaries.single.averagePercentage, 90.0);

    // Deleting the student cascades to copies, responses, and grades.
    await repo.deleteStudent(st.id);
    expect(await db.query('copies'), isEmpty);
    expect(await db.query('grades'), isEmpty);
    await db.close();
  });
}
