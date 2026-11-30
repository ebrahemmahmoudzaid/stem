import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/data/repository.dart';
import 'package:smartgrade/grading/grading_service.dart';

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

  test('exams + answer key validation; shrinking exam trims key', () async {
    final (repo, db) = await openRepo('${tmp.path}/b.db');
    await expectLater(repo.saveExam(body: {'title': 'x', 'total_questions': 101}), throwsA(isA<RepoException>()));
    await expectLater(repo.saveExam(body: {'title': 'x', 'total_questions': 5, 'choices_count': 5}), throwsA(isA<RepoException>()));
    final e = await repo.saveExam(body: {'title': 'Quiz', 'subject': 'Sci', 'total_questions': 4, 'choices_count': 3});
    expect(e.hasAnswerKey, isFalse);
    await expectLater(repo.saveAnswerKey(e.id, {1: 'A', 2: 'B', 3: 'C', 4: 'D'}), throwsA(isA<RepoException>())); // D invalid
    await expectLater(repo.saveAnswerKey(e.id, {1: 'A', 2: 'B'}), throwsA(isA<RepoException>())); // missing
    await repo.saveAnswerKey(e.id, {1: 'a', 2: 'B', 3: 'C', 4: 'A'});
    expect(await repo.answerKey(e.id), {1: 'A', 2: 'B', 3: 'C', 4: 'A'});
    expect((await repo.examById(e.id))!.hasAnswerKey, isTrue);
    await repo.saveExam(id: e.id, body: {'title': 'Quiz', 'total_questions': 2, 'choices_count': 3});
    expect(await repo.answerKey(e.id), {1: 'A', 2: 'B'});
    await db.close();
  });

  test('SCENARIO 9: data persists after closing and reopening the database (app restart)', () async {
    final path = '${tmp.path}/persist.db';
    var (repo, db) = await openRepo(path);
    final st = await repo.createStudent('202401', 'Sara Ahmed');
    final ex = await repo.saveExam(body: {'title': 'Math', 'total_questions': 3, 'choices_count': 4});
    await repo.saveAnswerKey(ex.id, {1: 'A', 2: 'B', 3: 'C'});
    final g = grade(const [
      ExtractedAnswer(1, 'A'),
      ExtractedAnswer(2, null, status: 'multiple', confidence: 0.9, marked: ['A', 'B']),
      ExtractedAnswer(3, 'D'),
    ], await repo.answerKey(ex.id), 3);
    final subId = await repo.saveSubmission(studentId: st.id, examId: ex.id, result: g, imagePath: '/img.jpg');
    await db.close(); // "app closed"

    (repo, db) = await openRepo(path); // "app reopened"
    expect((await repo.students()).single.fullName, 'Sara Ahmed');
    expect((await repo.exams()).single.hasAnswerKey, isTrue);
    final r = await repo.result(subId);
    expect([r.correct, r.wrong, r.review, r.unanswered], [1, 1, 1, 0]);
    expect(r.answers[1].status, 'needs_review');
    expect(r.answers[1].selectedAnswer, 'A/B');
    expect(r.imagePath, '/img.jpg');

    // manual review is persisted too
    await repo.overrideAnswer(subId, 2, 'b');
    await db.close();
    (repo, db) = await openRepo(path);
    final after = await repo.result(subId);
    expect(after.answers[1].status, 'correct');
    expect(after.answers[1].manuallyReviewed, isTrue);
    expect([after.correct, after.review, after.percentage], [2, 0, 66.67]);
    final stats = await repo.stats();
    expect([stats.totalStudents, stats.totalExams, stats.totalSubmissions, stats.pendingReview], [1, 1, 1, 0]);
    await db.close();
  });

  test('override validation and cascade delete', () async {
    final (repo, db) = await openRepo('${tmp.path}/c.db');
    final st = await repo.createStudent('1', 'A');
    final ex = await repo.saveExam(body: {'title': 'T', 'total_questions': 1, 'choices_count': 2});
    await repo.saveAnswerKey(ex.id, {1: 'A'});
    final id = await repo.saveSubmission(
        studentId: st.id, examId: ex.id, result: grade(const [ExtractedAnswer(1, 'A')], {1: 'A'}, 1), imagePath: '');
    await expectLater(repo.overrideAnswer(id, 1, 'C'), throwsA(isA<RepoException>())); // only A-B
    await expectLater(repo.overrideAnswer(id, 9, 'A'), throwsA(isA<RepoException>()));
    await repo.deleteExam(ex.id);
    expect(await repo.results(), isEmpty);
    expect(await db.query('student_answers'), isEmpty);
    await db.close();
  });
}
