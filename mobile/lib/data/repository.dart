import 'package:sqflite/sqflite.dart';

import '../grading/grading_service.dart';
import '../models/models.dart';

class RepoException implements Exception {
  final String message;
  RepoException(this.message);
  @override
  String toString() => message;
}

/// Offline data layer on the device's SQLite database.
///
/// Method names mirror the old REST client so screens did not have to be
/// rewritten. Nothing here touches the network.
class LocalRepository {
  LocalRepository(this.db);

  final Database db;
  static const _choices = ['A', 'B', 'C', 'D'];
  static final _codeRe = RegExp(r'^[A-Za-z0-9_-]+$');

  String _now() => DateTime.now().toUtc().toIso8601String();

  // ------------------------------------------------------------- students
  Future<List<Student>> students({String? search}) async {
    final s = search?.trim() ?? '';
    final rows = s.isEmpty
        ? await db.query('students', orderBy: 'full_name COLLATE NOCASE')
        : await db.query('students',
            where: 'full_name LIKE ? OR student_code LIKE ?',
            whereArgs: ['%$s%', '%$s%'],
            orderBy: 'full_name COLLATE NOCASE');
    return rows.map(Student.fromJson).toList();
  }

  Future<Student?> studentById(int id) async {
    final r = await db.query('students', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : Student.fromJson(r.first);
  }

  Future<Student?> studentByCode(String code) async {
    final r = await db.query('students', where: 'student_code = ?', whereArgs: [code.trim()]);
    return r.isEmpty ? null : Student.fromJson(r.first);
  }

  void _validateStudent(String code, String name) {
    if (code.trim().isEmpty || name.trim().isEmpty) throw RepoException('Student ID and name are required');
    if (code.trim().length > 32 || !_codeRe.hasMatch(code.trim())) {
      throw RepoException('Student ID: letters, digits, - or _ only (max 32)');
    }
    if (name.trim().length > 120) throw RepoException('Name too long');
  }

  Future<Student> createStudent(String code, String name) async {
    _validateStudent(code, name);
    if (await studentByCode(code) != null) throw RepoException("Student code '${code.trim()}' already exists");
    final id = await db.insert('students',
        {'student_code': code.trim(), 'full_name': name.trim(), 'created_at': _now()});
    return (await studentById(id))!;
  }

  Future<Student> updateStudent(int id, String code, String name) async {
    _validateStudent(code, name);
    final other = await studentByCode(code);
    if (other != null && other.id != id) throw RepoException('Student code already exists');
    final n = await db.update('students', {'student_code': code.trim(), 'full_name': name.trim()},
        where: 'id = ?', whereArgs: [id]);
    if (n == 0) throw RepoException('Student not found');
    return (await studentById(id))!;
  }

  Future<void> deleteStudent(int id) async {
    await db.delete('students', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------------- exams
  Future<List<Exam>> exams() async {
    final rows = await db.rawQuery('''
      SELECT e.*, (SELECT COUNT(*) FROM answer_keys k WHERE k.exam_id = e.id) AS key_count
      FROM exams e ORDER BY e.created_at DESC, e.id DESC''');
    return rows.map(_examFromRow).toList();
  }

  Exam _examFromRow(Map<String, Object?> r) => Exam.fromJson({
        ...r,
        'has_answer_key': ((r['key_count'] as int?) ?? 0) >= (r['total_questions'] as int),
      });

  Future<Exam?> examById(int id) async {
    final rows = await db.rawQuery('''
      SELECT e.*, (SELECT COUNT(*) FROM answer_keys k WHERE k.exam_id = e.id) AS key_count
      FROM exams e WHERE e.id = ?''', [id]);
    return rows.isEmpty ? null : _examFromRow(rows.first);
  }

  Future<void> _ensureUnscored(Transaction tx, int examId) async {
    final results = await tx.query('submissions', columns: ['id'],
        where: 'exam_id = ?', whereArgs: [examId], limit: 1);
    if (results.isNotEmpty) {
      throw RepoException('This exam has graded sheets. Create a new exam to change its settings or answer key.');
    }
  }

  Future<Exam> saveExam({int? id, required Map<String, dynamic> body}) async {
    final title = (body['title'] ?? '').toString().trim();
    final total = body['total_questions'] as int?;
    final choices = (body['choices_count'] ?? 4) as int;
    if (title.isEmpty) throw RepoException('Exam title is required');
    if (total == null || total < 1 || total > 100) throw RepoException('Number of questions must be 1-100');
    if (choices < 2 || choices > 4) throw RepoException('Number of choices must be 2-4');
    final values = {
      'title': title,
      'subject': (body['subject'] ?? '').toString().trim(),
      'description': (body['description'] ?? '').toString().trim(),
      'total_questions': total,
      'choices_count': choices,
    };
    late int examId;
    await db.transaction((txn) async {
      if (id == null) {
        examId = await txn.insert('exams', {...values, 'created_at': _now()});
      } else {
        examId = id;
        await _ensureUnscored(txn, examId);
        final n = await txn.update('exams', values, where: 'id = ?', whereArgs: [id]);
        if (n == 0) throw RepoException('Exam not found');
        // drop key entries that no longer fit the exam
        await txn.delete('answer_keys',
            where: 'exam_id = ? AND (question_number > ? OR correct_answer NOT IN (${List.filled(choices, '?').join(',')}))',
            whereArgs: [id, total, ..._choices.sublist(0, choices)]);
      }
    });
    return (await examById(examId))!;
  }

  Future<void> deleteExam(int id) async {
    await db.delete('exams', where: 'id = ?', whereArgs: [id]);
  }

  // ------------------------------------------------------------ answer keys
  Future<Map<int, String>> answerKey(int examId) async {
    final rows = await db.query('answer_keys', where: 'exam_id = ?', whereArgs: [examId], orderBy: 'question_number');
    return {for (final r in rows) r['question_number'] as int: r['correct_answer'] as String};
  }

  Future<void> saveAnswerKey(int examId, Map<int, String> answers) async {
    final exam = await examById(examId);
    if (exam == null) throw RepoException('Exam not found');
    final valid = _choices.sublist(0, exam.choicesCount);
    final errors = <String>[];
    final clean = <int, String>{};
    answers.forEach((q, a) {
      final v = a.trim().toUpperCase();
      if (q < 1 || q > exam.totalQuestions) {
        errors.add('Question $q outside 1..${exam.totalQuestions}');
      } else if (!valid.contains(v)) {
        errors.add("Question $q: '$v' not in ${valid.join(',')}");
      } else {
        clean[q] = v;
      }
    });
    final missing = [for (var q = 1; q <= exam.totalQuestions; q++) if (!clean.containsKey(q)) q];
    if (missing.isNotEmpty && errors.isEmpty) errors.add('Missing answers for questions: ${missing.take(20).join(', ')}');
    if (errors.isNotEmpty) throw RepoException(errors.join('\n'));
    await db.transaction((txn) async {
      await _ensureUnscored(txn, examId);
      await txn.delete('answer_keys', where: 'exam_id = ?', whereArgs: [examId]);
      final b = txn.batch();
      clean.forEach((q, a) => b.insert('answer_keys', {'exam_id': examId, 'question_number': q, 'correct_answer': a}));
      await b.commit(noResult: true);
    });
  }

  // ----------------------------------------------------------- submissions
  Future<int> saveSubmission({
    required int studentId,
    required int examId,
    required GradeResult result,
    required String imagePath,
    String? previewPath,
    List<String> warnings = const [],
    String source = 'manual',
  }) async {
    return db.transaction((txn) async {
      final id = await txn.insert('submissions', {
        'student_id': studentId,
        'exam_id': examId,
        'image_path': imagePath,
        'preview_path': previewPath,
        'total_questions': result.totalQuestions,
        'correct_count': result.correct,
        'wrong_count': result.wrong,
        'unanswered_count': result.unanswered,
        'review_count': result.needsReview,
        'percentage': result.percentage,
        'warnings': warnings.join('\n'),
        'source': source,
        'created_at': _now(),
      });
      final b = txn.batch();
      for (final d in result.details) {
        b.insert('student_answers', {
          'submission_id': id,
          'question_number': d.questionNumber,
          'selected_answer': d.selectedAnswer,
          'correct_answer': d.correctAnswer,
          'status': d.status,
          'confidence': d.confidence,
          'manually_reviewed': 0,
        });
      }
      await b.commit(noResult: true);
      return id;
    });
  }

  static const _summarySql = '''
    SELECT s.*, st.student_code, st.full_name AS student_name, e.title AS exam_title, e.choices_count
    FROM submissions s
    JOIN students st ON st.id = s.student_id
    JOIN exams e ON e.id = s.exam_id''';

  SubmissionResult _subFromRow(Map<String, Object?> r, [List<Map<String, Object?>> answers = const []]) {
    final total = r['total_questions'] as int;
    final correct = r['correct_count'] as int;
    return SubmissionResult.fromJson({
      ...r,
      'score': '$correct/$total',
      'warnings': ((r['warnings'] as String?) ?? '').split('\n').where((w) => w.isNotEmpty).toList(),
      'answers': [
        for (final a in answers) {...a, 'manually_reviewed': (a['manually_reviewed'] as int? ?? 0) == 1},
      ],
    });
  }

  Future<List<SubmissionResult>> results({int? examId, int? studentId, bool needsReviewOnly = false}) async {
    final where = <String>[];
    final args = <Object>[];
    if (examId != null) {
      where.add('s.exam_id = ?');
      args.add(examId);
    }
    if (studentId != null) {
      where.add('s.student_id = ?');
      args.add(studentId);
    }
    if (needsReviewOnly) where.add('s.review_count > 0');
    final sql = '$_summarySql ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY s.created_at DESC, s.id DESC';
    return (await db.rawQuery(sql, args)).map((r) => _subFromRow(r)).toList();
  }

  Future<SubmissionResult> result(int id) async {
    final rows = await db.rawQuery('$_summarySql WHERE s.id = ?', [id]);
    if (rows.isEmpty) throw RepoException('Result not found');
    final answers =
        await db.query('student_answers', where: 'submission_id = ?', whereArgs: [id], orderBy: 'question_number');
    return _subFromRow(rows.first, answers);
  }

  Future<void> deleteResult(int id) async {
    await db.delete('submissions', where: 'id = ?', whereArgs: [id]);
  }

  /// Teacher review: record what is really on the paper (null = blank) and recompute the score.
  Future<SubmissionResult> overrideAnswer(int resultId, int question, String? selected) async {
    final sub = await result(resultId);
    final sel = (selected == null || selected.trim().isEmpty) ? null : selected.trim().toUpperCase();
    if (sel != null && !_choices.sublist(0, sub.choicesCount).contains(sel)) {
      throw RepoException('Exam only has choices A-${_choices[sub.choicesCount - 1]}');
    }
    final ans = sub.answers.where((a) => a.questionNumber == question).toList();
    if (ans.isEmpty) throw RepoException('Question $question not in this result');
    final status = statusFor(sel, ans.first.correctAnswer);
    await db.transaction((txn) async {
      await txn.update(
          'student_answers', {'selected_answer': sel, 'status': status, 'confidence': 1.0, 'manually_reviewed': 1},
          where: 'submission_id = ? AND question_number = ?', whereArgs: [resultId, question]);
      final counts = await txn.rawQuery('''
        SELECT SUM(status='correct') c, SUM(status='wrong') w, SUM(status='unanswered') u,
               SUM(status='needs_review') r FROM student_answers WHERE submission_id = ?''', [resultId]);
      final c = (counts.first['c'] as int?) ?? 0;
      await txn.update(
          'submissions',
          {
            'correct_count': c,
            'wrong_count': (counts.first['w'] as int?) ?? 0,
            'unanswered_count': (counts.first['u'] as int?) ?? 0,
            'review_count': (counts.first['r'] as int?) ?? 0,
            'percentage': percentageOf(c, sub.totalQuestions),
          },
          where: 'id = ?',
          whereArgs: [resultId]);
    });
    return result(resultId);
  }

  // ------------------------------------------------------------ dashboard
  Future<DashboardStats> stats() async {
    final r = await db.rawQuery('''
      SELECT (SELECT COUNT(*) FROM students) s, (SELECT COUNT(*) FROM exams) e,
             (SELECT COUNT(*) FROM submissions) n, (SELECT AVG(percentage) FROM submissions) a,
             (SELECT COUNT(*) FROM submissions WHERE review_count > 0) rv''');
    final row = r.first;
    return DashboardStats(
      row['s'] as int,
      row['e'] as int,
      row['n'] as int,
      ((((row['a'] as num?) ?? 0).toDouble()) * 100).roundToDouble() / 100,
      pendingReview: row['rv'] as int,
    );
  }
}
