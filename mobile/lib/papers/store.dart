import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'layout.dart';

typedef RequestAI = Future<RowData> Function(String route, RowData body);

class RemoteException implements Exception {
  final int statusCode;
  final String message;

  const RemoteException(this.statusCode, this.message);

  @override
  String toString() => message;
}

class Remote {
  static const vault = FlutterSecureStorage();

  static Future<RowData> config() async {
    final raw = await vault.read(key: 'grading');
    if (raw == null || raw.trim().isEmpty) {
      return {};
    }
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  static Future<bool> isConfigured() async {
    try {
      final cfg = await config();
      final url = (cfg['url'] as String?) ?? '';
      final token = (cfg['token'] as String?) ?? '';
      return url.startsWith('https://') && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<void> save(String url, String token) async {
    final trimmedUrl = url.trim();
    var effectiveToken = token.trim();
    if (effectiveToken.isEmpty) {
      final existing = await config();
      effectiveToken = (existing['token'] as String?) ?? '';
    }
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        effectiveToken.isEmpty) {
      throw const FormatException(
          'Provide the HTTPS AI service address and access token.');
    }
    await vault.write(
      key: 'grading',
      value: jsonEncode({
        'url': trimmedUrl.replaceFirst(RegExp(r'/+$'), ''),
        'token': effectiveToken,
      }),
    );
  }

  static Future<void> clear() => vault.delete(key: 'grading');

  static Future<RowData> call(String route, RowData body) async {
    final settings = await config();
    if (settings.isEmpty) {
      throw StateError('Set up remote AI first.');
    }
    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse('${settings["url"]}/$route'))
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer ${settings["token"]}',
          'Content-Type': 'application/json',
        })
        ..body = jsonEncode(body);
      final response = await client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 95));
      if (response.statusCode != 200) {
        throw RemoteException(
          response.statusCode,
          'AI service returned ${response.statusCode}.',
        );
      }
      return Map<String, dynamic>.from(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map,
      );
    } finally {
      client.close();
    }
  }
}

class PaperStore {
  PaperStore(
    this.db, {
    this.request = Remote.call,
    Future<bool> Function()? isConfigured,
    this.storageDir,
  }) : _isConfigured = isConfigured ??
            (identical(request, Remote.call) ? Remote.isConfigured : _alwaysConfigured);

  static Future<bool> _alwaysConfigured() async => true;

  final Database db;
  final RequestAI request;
  final Future<bool> Function() _isConfigured;
  final Future<Directory> Function()? storageDir;
  final _random = Random.secure();
  static const channel = MethodChannel('smartgrade/omr');

  String token() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  Future<Map<String, dynamic>> engineStatus() async {
    try {
      final m = await channel.invokeMethod<Map>('status');
      return Map<String, dynamic>.from(m ?? const {});
    } catch (e) {
      return {'opencv': false, 'error': e.toString()};
    }
  }

  Future<String> _keepPageImage(String sourcePath) async {
    if (storageDir == null) {
      return sourcePath;
    }
    final src = File(sourcePath);
    if (!await src.exists()) {
      return sourcePath;
    }
    final dir = Directory(p.join((await storageDir!()).path, 'scans', 'papers'));
    await dir.create(recursive: true);
    if (p.isWithin(dir.path, src.path)) {
      return src.path;
    }
    final ext = p.extension(src.path).isEmpty ? '.jpg' : p.extension(src.path);
    final dest = p.join(dir.path, 'page_${DateTime.now().millisecondsSinceEpoch}$ext');
    return (await src.copy(dest)).path;
  }

  Future<int> publish(
    String title,
    String subject,
    List<RowData> questions,
    List<int> students,
  ) async {
    if (title.trim().isEmpty ||
        title.length > 42 ||
        students.isEmpty ||
        questions.isEmpty ||
        !subjects.contains(subject)) {
      throw const FormatException(
          'Enter an exam title and select questions and students.');
    }
    final layout = paginate(questions);
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((tx) async {
      final id = await tx.insert('papers', {
        'title': title.trim(),
        'subject': subject,
        'questions': jsonEncode(questions),
        'layout': jsonEncode(layout),
        'created_at': now,
      });
      for (final student in students) {
        for (int i = 0; i < layout.length; i++) {
          await tx.insert('copies', {
            'student': student,
            'paper': id,
            'page': i,
            'token': token(),
            'scanned': 0,
          });
        }
      }
      return id;
    });
  }

  Future<void> deletePaper(int paperId) async {
    final copyRows = await db.query(
      'copies',
      columns: ['page_image_path'],
      where: 'paper = ?',
      whereArgs: [paperId],
    );
    await db.delete('papers', where: 'id = ?', whereArgs: [paperId]);
    for (final row in copyRows) {
      final imgPath = row['page_image_path'] as String?;
      if (imgPath != null && imgPath.isNotEmpty) {
        try {
          final f = File(imgPath);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {
          // Ignore file cleanup failures.
        }
      }
    }
  }

  Future<RowData?> paperById(int id) async {
    final rows = await db.query('papers', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : rows.single;
  }

  Future<List<RowData>> copies(int id) => db.rawQuery(
      'SELECT c.*, s.full_name, s.student_code FROM copies c JOIN students s ON c.student = s.id WHERE c.paper = ? ORDER BY s.full_name COLLATE NOCASE, c.page',
      [id]);

  Future<List<RowData>> studentCopies(int paperId, int studentId) => db.rawQuery(
      'SELECT c.*, s.full_name, s.student_code FROM copies c JOIN students s ON c.student = s.id WHERE c.paper = ? AND c.student = ? ORDER BY c.page',
      [paperId, studentId]);

  Future<List<RowData>> papers() => db.query('papers', orderBy: 'id DESC');

  /// Scans a single exam page, verifies the student name/ID/exam/page QR payload
  /// against SQLite, grades MCQ bubbles offline, and queues essay crops for AI grading.
  Future<RowData> scan(String path) async {
    final storedPath = await _keepPageImage(path);
    final rawQr = await channel.invokeMethod<String>('identifyPaper', {'path': storedPath});
    if (rawQr == null || rawQr.trim().isEmpty) {
      throw StateError('No QR code found on this page.');
    }
    final RowData qr;
    final RowData copy;
    try {
      qr = parsePageQr(rawQr);
      final rows = await db.rawQuery('''
        SELECT c.*, p.layout, p.title, p.subject, p.questions, s.full_name, s.student_code
        FROM copies c
        JOIN papers p ON p.id = c.paper
        JOIN students s ON s.id = c.student
        WHERE c.token = ?
      ''', [qr['t']]);
      if (rows.isEmpty) {
        throw StateError('Unknown student QR. Use the device that issued this paper.');
      }
      copy = rows.single;
      if (copy['paper'] != qr['p'] ||
          copy['page'] != qr['pg'] ||
          copy['student_code'] != qr['id']) {
        throw StateError('QR student or exam details do not match this paper.');
      }
      if (copy['scanned'] == 1) {
        throw StateError('This page has already been scanned.');
      }
    } catch (_) {
      await channel.invokeMethod<void>('closePaper').catchError((_) {});
      rethrow;
    }

    final layout = jsonDecode(copy['layout'] as String) as List;
    final boxes = layout[copy['page'] as int];
    final data = await channel.invokeListMethod('readPaper', {
      'token': qr['t'],
      'boxes': boxes,
    });
    final parsedAnswers = data!.map((a) => Map<String, dynamic>.from(a as Map)).toList();
    final reviewCount = await record(copy, parsedAnswers, pageImagePath: storedPath);

    final remainingRows = await db.query(
      'copies',
      columns: ['page'],
      where: 'paper = ? AND student = ? AND scanned = 0',
      whereArgs: [copy['paper'], copy['student']],
      orderBy: 'page ASC',
    );
    final missingPages = [for (final r in remainingRows) (r['page'] as int) + 1];

    return {
      ...copy,
      'qr': qr,
      'total_pages': layout.length,
      'missing_pages': missingPages,
      'mcq_needs_review': reviewCount,
      'page_image_path': storedPath,
    };
  }

  Future<int> record(
    RowData copy,
    List<RowData> data, {
    String? pageImagePath,
  }) async {
    final questions = jsonDecode(copy['questions'] as String) as List;
    final boxes = (jsonDecode(copy['layout'] as String) as List)[copy['page'] as int] as List;
    if (data.length != boxes.length) {
      throw StateError('Incomplete page');
    }
    var reviewCount = 0;
    await db.transaction((tx) async {
      final n = await tx.update(
        'copies',
        {
          'scanned': 1,
          if (pageImagePath != null) 'page_image_path': pageImagePath,
        },
        where: 'token = ? AND scanned = 0',
        whereArgs: [copy['token']],
      );
      if (n != 1) {
        throw StateError('Duplicate or unknown page');
      }
      for (final (i, a) in data.indexed) {
        final idx = a['q'] as int;
        if (idx != boxes[i]['q'] || a['crop'] == null) {
          throw StateError('Invalid page layout');
        }
        await tx.insert('responses', {'token': copy['token'], ...a});
        final q = questions[idx] as Map<String, dynamic>;
        if (q['kind'] == 'Choice') {
          final mark = (a['mark'] as String?) ?? '';
          final isAmbiguous = mark == '?';
          if (isAmbiguous) {
            reviewCount++;
          }
          final status = isAmbiguous
              ? 'needs_review'
              : mark.isEmpty
                  ? 'blank'
                  : (mark == q['answer'] ? 'correct' : 'wrong');
          await tx.insert('grades', {
            'paper': copy['paper'],
            'student': copy['student'],
            'q': idx,
            'result': jsonEncode({
              'source': 'omr',
              'mark': mark,
              'status': status,
              'score': (!isAmbiguous && mark == q['answer']) ? q['marks'] : 0,
              'needs_review': isAmbiguous,
              'transcript': isAmbiguous
                  ? 'Double or ambiguous mark'
                  : (mark.isEmpty ? 'Blank' : mark),
              'explanation': isAmbiguous
                  ? 'Marked 0 — double or ambiguous bubble requires teacher review'
                  : 'Offline MCQ grading • Key: ${q["answer"]}',
            }),
          });
        }
      }
    });
    return reviewCount;
  }

  /// Resolves an offline MCQ question that had a double or ambiguous bubble mark.
  /// Strictly rejects essay/written questions: essays use the AI response only.
  Future<void> resolveMcqReview(
    int paper,
    int student,
    int qIndex,
    String? selected,
  ) async {
    final paperRows = await db.query('papers', where: 'id = ?', whereArgs: [paper]);
    if (paperRows.isEmpty) {
      throw StateError('Exam not found');
    }
    final questions = jsonDecode(paperRows.single['questions'] as String) as List;
    if (qIndex < 0 || qIndex >= questions.length) {
      throw const FormatException('Invalid question index');
    }
    final q = Map<String, dynamic>.from(questions[qIndex] as Map);
    if (q['kind'] != 'Choice') {
      throw StateError('Essay questions are graded by AI only and cannot be reviewed.');
    }
    final options = q['options'] as List;
    final clean = (selected ?? '').trim().toUpperCase();
    if (clean.isNotEmpty && !'ABCD'.substring(0, options.length).split('').contains(clean)) {
      throw FormatException('Choice must be A–${"ABCD"[options.length - 1]} or blank.');
    }
    final gradeRows = await db.query(
      'grades',
      where: 'paper = ? AND student = ? AND q = ?',
      whereArgs: [paper, student, qIndex],
    );
    if (gradeRows.isEmpty) {
      throw StateError('Grade unavailable');
    }
    final current = jsonDecode(gradeRows.single['result'] as String) as Map<String, dynamic>;
    final flagged = current['needs_review'] == true ||
        (current['needs_review'] == null && current['estimated'] == true);
    if (!flagged) {
      throw StateError('This MCQ question does not require review.');
    }
    final status = clean.isEmpty
        ? 'blank'
        : (clean == q['answer'] ? 'correct' : 'wrong');
    final updated = {
      'source': 'omr',
      'mark': clean,
      'status': status,
      'score': clean == q['answer'] ? q['marks'] : 0,
      'needs_review': false,
      'transcript': clean.isEmpty ? 'Blank' : clean,
      'explanation': 'Resolved double/ambiguous MCQ • Key: ${q["answer"]}',
    };
    await db.update(
      'grades',
      {'result': jsonEncode(updated)},
      where: 'paper = ? AND student = ? AND q = ?',
      whereArgs: [paper, student, qIndex],
    );
  }

  Future<List<RowData>> grades(int paper, int student) => db.query(
        'grades',
        where: 'paper = ? AND student = ?',
        whereArgs: [paper, student],
        orderBy: 'q',
      );

  Future<List<RowData>> crops(int paper, int student, int q) => db.rawQuery(
      'SELECT r.crop FROM responses r JOIN copies c ON r.token = c.token WHERE c.paper = ? AND c.student = ? AND r.q = ? ORDER BY c.page',
      [paper, student, q]);

  Future<List<RowData>> pageImages(int paper, int student) => db.query(
        'copies',
        columns: ['page', 'page_image_path', 'scanned'],
        where: 'paper = ? AND student = ?',
        whereArgs: [paper, student],
        orderBy: 'page ASC',
      );

  Future<int> pendingAiCount() async {
    final rows = await db.rawQuery('''
      SELECT COUNT(*) AS cnt FROM (
        SELECT DISTINCT c.paper, c.student, r.q
        FROM copies c
        JOIN responses r ON c.token = r.token
        LEFT JOIN grades g ON g.paper = c.paper AND g.student = c.student AND g.q = r.q
        WHERE r.mark IS NULL AND g.q IS NULL AND NOT EXISTS (
          SELECT 1 FROM copies other
          WHERE other.paper = c.paper AND other.student = c.student AND other.scanned = 0
        )
      )
    ''');
    return (rows.first['cnt'] as int?) ?? 0;
  }

  bool running = false;
  String? error;

  // Complete, ungraded written responses form the durable job queue.
  // The AI API response is stored directly as the authoritative final grade.
  Future<void> sync() async {
    if (running) {
      return;
    }
    running = true;
    try {
      error = null;
      if (!await _isConfigured()) {
        return;
      }
      final jobs = await db.rawQuery('''
        SELECT DISTINCT c.paper, c.student, p.questions, r.q
        FROM copies c
        JOIN responses r ON c.token = r.token
        JOIN papers p ON p.id = c.paper
        LEFT JOIN grades g ON g.paper = c.paper AND g.student = c.student AND g.q = r.q
        WHERE r.mark IS NULL AND g.q IS NULL AND NOT EXISTS (
          SELECT 1 FROM copies other
          WHERE other.paper = c.paper AND other.student = c.student AND other.scanned = 0
        )
      ''');
      for (final RowData job in jobs) {
        try {
          final q = Map<String, dynamic>.from(
            (jsonDecode(job['questions'] as String) as List)[job['q'] as int] as Map,
          );
          q.remove('extra');
          final images = await crops(job['paper'] as int, job['student'] as int, job['q'] as int);
          if (images.isEmpty) {
            continue;
          }
          final result = await request('grade', {
            'question': q,
            'images': images.map((r) => base64Encode(r['crop'] as List<int>)).toList(),
          });
          final points = result['points'];
          final rubric = q['rubric'] as List;
          if (points is! List ||
              points.length != rubric.length ||
              points.indexed.any((e) =>
                  e.$2 is! num ||
                  !(e.$2 as num).isFinite ||
                  (e.$2 as num) < 0 ||
                  (e.$2 as num) > (rubric[e.$1]['points'] as num))) {
            throw const FormatException('Invalid remote AI grade');
          }
          final score = points.fold<num>(0, (n, v) => n + (v as num));
          final stored = <String, dynamic>{
            'source': 'ai',
            'score': score,
            'points': points,
            'transcript': (result['transcript'] ?? '').toString(),
            'explanation': (result['explanation'] ?? '').toString(),
            if (result['model'] != null) 'model': result['model'],
            'needs_review': false,
          };
          await db.insert(
            'grades',
            {
              'paper': job['paper'],
              'student': job['student'],
              'q': job['q'],
              'result': jsonEncode(stored),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } catch (e) {
          error = e.toString();
          if (e is SocketException ||
              e is http.ClientException ||
              e is TimeoutException ||
              (e is RemoteException && const {401, 429, 500, 502, 503}.contains(e.statusCode)) ||
              e is StateError) {
            break;
          }
        }
      }
    } catch (e) {
      error = e.toString();
    } finally {
      running = false;
    }
  }
}
