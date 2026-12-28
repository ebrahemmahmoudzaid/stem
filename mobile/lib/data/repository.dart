import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/models.dart';

class RepoException implements Exception {
  final String message;
  RepoException(this.message);
  @override
  String toString() => message;
}

/// Offline SQLite data layer for students, exam history, performance analytics,
/// and MCQ-only double/ambiguous review queue. Nothing here touches the network.
class LocalRepository {
  LocalRepository(this.db);

  final Database db;
  static final _codeRe = RegExp(r'^[A-Za-z0-9_-]+$');

  String _now() => DateTime.now().toUtc().toIso8601String();

  static double _round2(double v) => (v * 100).roundToDouble() / 100;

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

  Future<List<StudentSummary>> studentSummaries({String? search}) async {
    final list = await students(search: search);
    if (list.isEmpty) {
      return [];
    }
    final allHistory = await history();
    final byStudent = <int, List<ExamHistoryItem>>{};
    for (final item in allHistory) {
      byStudent.putIfAbsent(item.studentId, () => []).add(item);
    }
    return [
      for (final st in list)
        () {
          final items = byStudent[st.id] ?? const [];
          final done = items.where((i) => i.status == 'complete').toList();
          final avg = done.isEmpty
              ? null
              : _round2(done.fold<double>(0, (s, i) => s + i.percentage) / done.length);
          return StudentSummary(
            student: st,
            assignedExams: items.length,
            completedExams: done.length,
            averagePercentage: avg,
          );
        }(),
    ];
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
    if (code.trim().isEmpty || name.trim().isEmpty) {
      throw RepoException('Student ID and name are required');
    }
    if (code.trim().length > 32 || !_codeRe.hasMatch(code.trim())) {
      throw RepoException('Student ID: letters, digits, - or _ only (max 32)');
    }
    if (name.trim().length > 120) {
      throw RepoException('Name too long');
    }
  }

  Future<Student> createStudent(String code, String name) async {
    _validateStudent(code, name);
    if (await studentByCode(code) != null) {
      throw RepoException("Student code '${code.trim()}' already exists");
    }
    final id = await db.insert('students', {
      'student_code': code.trim(),
      'full_name': name.trim(),
      'created_at': _now(),
    });
    return (await studentById(id))!;
  }

  Future<Student> updateStudent(int id, String code, String name) async {
    _validateStudent(code, name);
    final other = await studentByCode(code);
    if (other != null && other.id != id) {
      throw RepoException('Student code already exists');
    }
    final n = await db.update(
      'students',
      {'student_code': code.trim(), 'full_name': name.trim()},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (n == 0) {
      throw RepoException('Student not found');
    }
    return (await studentById(id))!;
  }

  Future<void> deleteStudent(int id) async {
    await db.delete('students', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------- history & performance
  static bool _isMcqReviewNeeded(Map<String, dynamic> q, Map<String, dynamic> res) {
    if (q['kind'] != 'Choice') {
      return false;
    }
    return res['needs_review'] == true || (res['needs_review'] == null && res['estimated'] == true);
  }

  Future<List<ExamHistoryItem>> history({
    int? paperId,
    int? studentId,
    String? statusFilter,
  }) async {
    final where = <String>[];
    final args = <Object>[];
    if (paperId != null) {
      where.add('c.paper = ?');
      args.add(paperId);
    }
    if (studentId != null) {
      where.add('c.student = ?');
      args.add(studentId);
    }
    final copyRows = await db.rawQuery('''
      SELECT c.paper, c.student, c.page, c.scanned,
             p.title, p.subject, p.questions, p.created_at,
             s.student_code, s.full_name
      FROM copies c
      JOIN papers p ON p.id = c.paper
      JOIN students s ON s.id = c.student
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY p.id DESC, s.full_name COLLATE NOCASE, c.page ASC
    ''', args);
    if (copyRows.isEmpty) {
      return [];
    }

    final gradeWhere = <String>[];
    final gradeArgs = <Object>[];
    if (paperId != null) {
      gradeWhere.add('paper = ?');
      gradeArgs.add(paperId);
    }
    if (studentId != null) {
      gradeWhere.add('student = ?');
      gradeArgs.add(studentId);
    }
    final gradeRows = await db.query(
      'grades',
      where: gradeWhere.isEmpty ? null : gradeWhere.join(' AND '),
      whereArgs: gradeArgs.isEmpty ? null : gradeArgs,
    );
    final gradesByKey = <(int, int), Map<int, Map<String, dynamic>>>{};
    for (final g in gradeRows) {
      final key = (g['paper'] as int, g['student'] as int);
      gradesByKey.putIfAbsent(key, () => {})[g['q'] as int] =
          jsonDecode(g['result'] as String) as Map<String, dynamic>;
    }

    // Group copies by (paper, student) preserving order.
    final grouped = <(int, int), List<Map<String, Object?>>>{};
    for (final row in copyRows) {
      final key = (row['paper'] as int, row['student'] as int);
      grouped.putIfAbsent(key, () => []).add(row);
    }

    final items = <ExamHistoryItem>[];
    for (final entry in grouped.entries) {
      final (pid, sid) = entry.key;
      final pages = entry.value;
      final first = pages.first;
      final questions = (jsonDecode(first['questions'] as String) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final missing = <int>[];
      int scanned = 0;
      for (final p in pages) {
        if ((p['scanned'] as int?) == 1) {
          scanned++;
        } else {
          missing.add((p['page'] as int) + 1);
        }
      }
      final gmap = gradesByKey[(pid, sid)] ?? const <int, Map<String, dynamic>>{};
      double totalScore = 0;
      double maxScore = 0;
      int pendingMcq = 0;
      int pendingAi = 0;
      for (var i = 0; i < questions.length; i++) {
        final q = questions[i];
        maxScore += (q['marks'] as num).toDouble();
        final res = gmap[i];
        if (res != null) {
          totalScore += ((res['score'] as num?) ?? 0).toDouble();
          if (_isMcqReviewNeeded(q, res)) {
            pendingMcq++;
          }
        } else if (missing.isEmpty && q['kind'] != 'Choice') {
          pendingAi++;
        }
      }
      final String status;
      if (missing.isNotEmpty) {
        status = 'missing_pages';
      } else if (pendingAi > 0 || gmap.length < questions.length) {
        status = 'waiting_ai';
      } else if (pendingMcq > 0) {
        status = 'needs_review';
      } else {
        status = 'complete';
      }
      if (statusFilter != null && statusFilter != 'all' && status != statusFilter) {
        continue;
      }
      final pct = maxScore <= 0 ? 0.0 : _round2(totalScore * 100 / maxScore);
      items.add(ExamHistoryItem(
        paperId: pid,
        paperTitle: first['title'] as String,
        subject: first['subject'] as String,
        createdAt: (first['created_at'] as String?) ?? '',
        studentId: sid,
        studentCode: first['student_code'] as String,
        studentName: first['full_name'] as String,
        totalPages: pages.length,
        scannedPages: scanned,
        missingPages: missing,
        totalScore: _round2(totalScore),
        maxScore: _round2(maxScore),
        percentage: pct,
        pendingMcqReview: pendingMcq,
        pendingAi: pendingAi,
        status: status,
      ));
    }
    return items;
  }

  Future<StudentPerformance> studentPerformance(int studentId) async {
    final st = await studentById(studentId);
    if (st == null) {
      throw RepoException('Student not found');
    }
    final copyRows = await db.rawQuery('''
      SELECT c.paper, c.page, c.scanned, p.title, p.subject, p.questions, p.created_at
      FROM copies c
      JOIN papers p ON p.id = c.paper
      WHERE c.student = ?
      ORDER BY p.id DESC, c.page ASC
    ''', [studentId]);
    final gradeRows = await db.query('grades', where: 'student = ?', whereArgs: [studentId]);
    final gradesByPaper = <int, Map<int, Map<String, dynamic>>>{};
    for (final g in gradeRows) {
      gradesByPaper.putIfAbsent(g['paper'] as int, () => {})[g['q'] as int] =
          jsonDecode(g['result'] as String) as Map<String, dynamic>;
    }

    final grouped = <int, List<Map<String, Object?>>>{};
    for (final row in copyRows) {
      grouped.putIfAbsent(row['paper'] as int, () => []).add(row);
    }

    final examList = <StudentExamSummary>[];
    final subjectAccum = <String, ({int count, double score, double max, double pctSum})>{};
    double totalMcqScore = 0, totalMcqMax = 0;
    double totalEssayScore = 0, totalEssayMax = 0;
    double completedPctSum = 0;
    int completedCount = 0;

    for (final entry in grouped.entries) {
      final pid = entry.key;
      final pages = entry.value;
      final first = pages.first;
      final questions = (jsonDecode(first['questions'] as String) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final missing = <int>[];
      int scanned = 0;
      for (final p in pages) {
        if ((p['scanned'] as int?) == 1) {
          scanned++;
        } else {
          missing.add((p['page'] as int) + 1);
        }
      }
      final gmap = gradesByPaper[pid] ?? const <int, Map<String, dynamic>>{};
      double mcqScore = 0, mcqMax = 0, essayScore = 0, essayMax = 0;
      int pendingMcq = 0, pendingAi = 0;

      for (var i = 0; i < questions.length; i++) {
        final q = questions[i];
        final m = (q['marks'] as num).toDouble();
        final res = gmap[i];
        final isChoice = q['kind'] == 'Choice';
        if (isChoice) {
          mcqMax += m;
        } else {
          essayMax += m;
        }
        if (res != null) {
          final sc = ((res['score'] as num?) ?? 0).toDouble();
          if (isChoice) {
            mcqScore += sc;
            if (_isMcqReviewNeeded(q, res)) {
              pendingMcq++;
            }
          } else {
            essayScore += sc;
          }
        } else if (missing.isEmpty && !isChoice) {
          pendingAi++;
        }
      }

      final totalScore = mcqScore + essayScore;
      final maxScore = mcqMax + essayMax;
      final pct = maxScore <= 0 ? 0.0 : _round2(totalScore * 100 / maxScore);
      final String status;
      if (missing.isNotEmpty) {
        status = 'missing_pages';
      } else if (pendingAi > 0 || gmap.length < questions.length) {
        status = 'waiting_ai';
      } else if (pendingMcq > 0) {
        status = 'needs_review';
      } else {
        status = 'complete';
      }

      final subject = first['subject'] as String;
      if (status == 'complete') {
        completedCount++;
        completedPctSum += pct;
        totalMcqScore += mcqScore;
        totalMcqMax += mcqMax;
        totalEssayScore += essayScore;
        totalEssayMax += essayMax;
        final prev = subjectAccum[subject] ?? (count: 0, score: 0.0, max: 0.0, pctSum: 0.0);
        subjectAccum[subject] = (
          count: prev.count + 1,
          score: prev.score + totalScore,
          max: prev.max + maxScore,
          pctSum: prev.pctSum + pct,
        );
      }

      examList.add(StudentExamSummary(
        paperId: pid,
        title: first['title'] as String,
        subject: subject,
        createdAt: (first['created_at'] as String?) ?? '',
        totalPages: pages.length,
        scannedPages: scanned,
        missingPages: missing,
        totalQuestions: questions.length,
        gradedQuestions: gmap.length,
        mcqScore: _round2(mcqScore),
        mcqMax: _round2(mcqMax),
        essayScore: _round2(essayScore),
        essayMax: _round2(essayMax),
        totalScore: _round2(totalScore),
        maxScore: _round2(maxScore),
        percentage: pct,
        pendingMcqReview: pendingMcq,
        pendingAi: pendingAi,
        status: status,
      ));
    }

    final subjects = [
      for (final e in subjectAccum.entries)
        SubjectPerformance(
          subject: e.key,
          completedExams: e.value.count,
          totalScore: _round2(e.value.score),
          maxScore: _round2(e.value.max),
          averagePercentage: _round2(e.value.pctSum / e.value.count),
        ),
    ]..sort((a, b) => b.averagePercentage.compareTo(a.averagePercentage));

    return StudentPerformance(
      student: st,
      assignedExams: examList.length,
      completedExams: completedCount,
      pendingExams: examList.length - completedCount,
      overallAverage: completedCount == 0 ? 0.0 : _round2(completedPctSum / completedCount),
      mcqAverage: totalMcqMax <= 0 ? null : _round2(totalMcqScore * 100 / totalMcqMax),
      essayAverage: totalEssayMax <= 0 ? null : _round2(totalEssayScore * 100 / totalEssayMax),
      subjects: subjects,
      history: examList,
    );
  }

  /// Returns only offline MCQ (Choice) questions flagged with double or ambiguous marks.
  /// Essays are graded strictly by the AI API and never appear in teacher review.
  Future<List<PendingMcqReview>> pendingMcqReviews() async {
    final rows = await db.rawQuery('''
      SELECT g.paper, g.student, g.q, g.result,
             p.title, p.subject, p.questions,
             s.student_code, s.full_name
      FROM grades g
      JOIN papers p ON p.id = g.paper
      JOIN students s ON s.id = g.student
      ORDER BY p.id DESC, s.full_name COLLATE NOCASE, g.q ASC
    ''');
    final out = <PendingMcqReview>[];
    for (final row in rows) {
      final questions = jsonDecode(row['questions'] as String) as List;
      final qi = row['q'] as int;
      if (qi < 0 || qi >= questions.length) {
        continue;
      }
      final q = Map<String, dynamic>.from(questions[qi] as Map);
      final res = jsonDecode(row['result'] as String) as Map<String, dynamic>;
      if (!_isMcqReviewNeeded(q, res)) {
        continue;
      }
      out.add(PendingMcqReview(
        paperId: row['paper'] as int,
        paperTitle: row['title'] as String,
        subject: row['subject'] as String,
        studentId: row['student'] as int,
        studentCode: row['student_code'] as String,
        studentName: row['full_name'] as String,
        questionIndex: qi,
        prompt: q['prompt'] as String,
        options: (q['options'] as List).map((e) => e.toString()).toList(),
        correctAnswer: q['answer'] as String,
        marks: (q['marks'] as num).toInt(),
        transcript: (res['transcript'] ?? '?').toString(),
        explanation: (res['explanation'] ?? 'Double or ambiguous mark').toString(),
      ));
    }
    return out;
  }

  // ------------------------------------------------------------ dashboard
  Future<DashboardStats> stats() async {
    final counts = await db.rawQuery('''
      SELECT (SELECT COUNT(*) FROM students) s,
             (SELECT COUNT(*) FROM papers) p
    ''');
    final items = await history();
    final completed = items.where((i) => i.status == 'complete').toList();
    final avg = completed.isEmpty
        ? 0.0
        : _round2(completed.fold<double>(0, (s, i) => s + i.percentage) / completed.length);
    final pendingMcq = items.fold<int>(0, (s, i) => s + i.pendingMcqReview);
    final pendingAi = items.fold<int>(0, (s, i) => s + i.pendingAi);
    return DashboardStats(
      totalStudents: counts.first['s'] as int,
      totalExams: counts.first['p'] as int,
      completedPapers: completed.length,
      averageScore: avg,
      pendingMcqReview: pendingMcq,
      pendingAi: pendingAi,
    );
  }
}
