import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import 'layout.dart';

typedef RequestAI = Future<RowData> Function(String route, RowData body);

class Remote {
  static const vault = FlutterSecureStorage();
  static Future<RowData> config() async =>
      jsonDecode(await vault.read(key: 'grading') ?? '{}');
  static Future<void> save(String url, String token) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        token.isEmpty) {
      throw const FormatException(
          'Provide the HTTPS grading service address and teacher token.');
    }
    await vault.write(
        key: 'grading',
        value: jsonEncode(
            {'url': url.replaceFirst(RegExp(r'/+$'), ''), 'token': token}));
  }

  static Future<RowData> call(String route, RowData body) async {
    final settings = await config();
    if (settings.isEmpty) throw StateError('Set up remote AI first.');
    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse('${settings["url"]}/$route'))
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer ${settings["token"]}',
          'Content-Type': 'application/json'
        })
        ..body = jsonEncode(body);
      final response = await client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 95));
      if (response.statusCode != 200) {
        throw StateError('AI service returned ${response.statusCode}.');
      }
      return jsonDecode(utf8.decode(response.bodyBytes));
    } finally {
      client.close();
    }
  }
}

class PaperStore {
  PaperStore(this.db, {this.request = Remote.call});
  final Database db;
  final RequestAI request;
  final _random = Random.secure();
  static const channel = MethodChannel('smartgrade/omr');
  String token() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  Future<int> publish(String title, String subject, List<RowData> questions,
      List<int> students) async {
    if (title.trim().isEmpty ||
        title.length > 42 ||
        students.isEmpty ||
        questions.isEmpty ||
        !subjects.contains(subject)) {
      throw const FormatException(
          'Enter a title and select questions and students.');
    }
    final layout = paginate(questions);
    return db.transaction((tx) async {
      final id = await tx.insert('papers', {
        'title': title,
        'subject': subject,
        'questions': jsonEncode(questions),
        'layout': jsonEncode(layout)
      });
      for (final student in students) {
        for (int i = 0; i < layout.length; i++) {
          await tx.insert('copies',
              {'student': student, 'paper': id, 'page': i, 'token': token()});
        }
      }
      return id;
    });
  }

  Future<List<RowData>> copies(int id) => db.rawQuery(
      'SELECT c.*,s.full_name,s.student_code FROM copies c JOIN students s ON c.student=s.id WHERE paper=? ORDER BY student,page',
      [id]);
  Future<List<RowData>> papers() => db.query('papers', orderBy: 'id DESC');
  Future<RowData> scan(String path) async {
    final id =
        await channel.invokeMethod<String>('identifyPaper', {'path': path});
    final RowData copy;
    try {
      final rows = await db.rawQuery(
          'SELECT c.*,p.layout,p.title,p.questions,s.full_name FROM copies c JOIN papers p ON p.id=c.paper JOIN students s ON s.id=c.student WHERE token=?',
          [id]);
      if (rows.isEmpty) {
        throw StateError('Unknown QR. Use the device that issued this paper.');
      }
      copy = rows.single;
      if (copy['scanned'] == 1) {
        throw StateError('This page has already been scanned.');
      }
    } catch (_) {
      await channel.invokeMethod<void>('closePaper').catchError((_) {});
      rethrow;
    }
    final boxes = jsonDecode(copy['layout'])[copy['page']];
    final data = await channel
        .invokeListMethod('readPaper', {'token': id, 'boxes': boxes});
    await record(copy, data!.map((a) => Map<String, dynamic>.from(a)).toList());
    return copy;
  }

  Future<void> record(RowData copy, List<RowData> data) async {
    final questions = jsonDecode(copy['questions']);
    final boxes = jsonDecode(copy['layout'])[copy['page']] as List;
    if (data.length != boxes.length) throw StateError('Incomplete page');
    await db.transaction((tx) async {
      final n = await tx.update('copies', {'scanned': 1},
          where: 'token=? AND scanned=0', whereArgs: [copy['token']]);
      if (n != 1) throw StateError('Duplicate or unknown page');
      for (final (i, a) in data.indexed) {
        final idx = a['q'];
        if (idx != boxes[i]['q'] || a['crop'] == null) {
          throw StateError('Invalid page layout');
        }
        await tx.insert('responses', {'token': copy['token'], ...a});
        final q = questions[idx];
        if (q['kind'] == 'Choice') {
          final mark = a['mark'];
          await tx.insert('grades', {
            'paper': copy['paper'],
            'student': copy['student'],
            'q': idx,
            'result': jsonEncode({
              'score': mark == q['answer'] ? q['marks'] : 0,
              'estimated': mark == '?',
              'transcript': mark == '' ? 'Blank' : mark,
              'explanation': mark == '?'
                  ? 'Multiple or faint marks. Check the original.'
                  : 'Key: ${q["answer"]}'
            })
          });
        }
      }
    });
  }

  Future<List<RowData>> grades(int paper, int student) => db.query('grades',
      where: 'paper=? AND student=?',
      whereArgs: [paper, student],
      orderBy: 'q');
  Future<List<RowData>> crops(int paper, int student, int q) => db.rawQuery(
      'SELECT r.crop FROM responses r JOIN copies c ON r.token=c.token WHERE c.paper=? AND c.student=? AND r.q=? ORDER BY c.page',
      [paper, student, q]);

  Future<void> correct(int paper, int student, int q, double value) async {
    final RowData row =
        (await db.query('papers', where: 'id=?', whereArgs: [paper])).single;
    if (!value.isFinite ||
        value < 0 ||
        value > jsonDecode(row['questions'])[q]['marks']) {
      throw const FormatException('Score outside question range');
    }
    await db.transaction((tx) async {
      final count = await tx.update('grades', {'correction': value},
          where: 'paper=? AND student=? AND q=?',
          whereArgs: [paper, student, q]);
      if (count != 1) throw StateError('Grade unavailable');
      await tx.insert('corrections', {
        'paper': paper,
        'student': student,
        'q': q,
        'points': value,
        'changed': DateTime.now().toUtc().toIso8601String()
      });
    });
  }

  bool running = false;
  String? error;
  // Complete, ungraded responses are the durable job queue. A scan is immutable.
  Future<void> sync() async {
    if (running) return;
    running = true;
    try {
      error = null;
      final jobs =
          await db.rawQuery('''SELECT DISTINCT c.paper,c.student,p.questions,r.q
 FROM copies c JOIN responses r ON c.token=r.token JOIN papers p ON p.id=c.paper
 LEFT JOIN grades g ON g.paper=c.paper AND g.student=c.student AND g.q=r.q
 WHERE r.mark IS NULL AND g.q IS NULL AND NOT EXISTS
 (SELECT 1 FROM copies other WHERE other.paper=c.paper AND other.student=c.student AND other.scanned=0)''');
      for (final RowData job in jobs) {
        try {
          final q = jsonDecode(job['questions'])[job['q']] as RowData;
          q.remove('extra');
          final images = await crops(job['paper'], job['student'], job['q']);
          if (images.isEmpty) continue;
          final result = await request('grade', {
            'question': q,
            'images': images.map((r) => base64Encode(r['crop'])).toList()
          });
          final points = result['points'] as List;
          final rubric = q['rubric'] as List;
          if (points.length != rubric.length ||
              result['estimated'] is! bool ||
              points.indexed.any((e) =>
                  e.$2 is! num ||
                  !(e.$2 as num).isFinite ||
                  (e.$2 as num) < 0 ||
                  (e.$2 as num) > rubric[e.$1]['points'])) {
            throw const FormatException('Invalid remote grade');
          }
          result['score'] = points.fold<num>(0, (n, v) => n + v);
          await db.insert(
              'grades',
              {
                'paper': job['paper'],
                'student': job['student'],
                'q': job['q'],
                'result': jsonEncode(result)
              },
              conflictAlgorithm: ConflictAlgorithm.ignore);
        } catch (e) {
          error = e.toString();
          // A single invalid response must not block other students.
          if (e is http.ClientException ||
              e is TimeoutException ||
              error!.contains('401') ||
              error!.contains('429') ||
              error!.contains('503') ||
              error!.contains('Set up remote')) {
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
