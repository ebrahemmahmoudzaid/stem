import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/models.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  ApiException(this.message, [this.statusCode]);
  @override
  String toString() => message;
}

/// REST client for the SmartGrade FastAPI backend.
class ApiService {
  ApiService(this.baseUrlProvider);

  final String Function() baseUrlProvider;
  final http.Client _client = http.Client();
  static const _timeout = Duration(seconds: 15);
  static const _scanTimeout = Duration(seconds: 90);

  Uri _u(String path, [Map<String, String>? q]) => Uri.parse('${baseUrlProvider()}$path').replace(queryParameters: q);

  String get baseUrl => baseUrlProvider();

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    http.Response r;
    try {
      r = await call().timeout(_timeout);
    } on TimeoutException {
      throw ApiException('Server did not respond. Check the backend URL in Settings '
          '(${baseUrlProvider()}) and that the phone is on the same Wi-Fi.');
    } on SocketException catch (e) {
      throw ApiException('Cannot reach server at ${baseUrlProvider()}: ${e.message}');
    } on http.ClientException catch (e) {
      throw ApiException('Connection error: ${e.message}');
    }
    return _decode(r);
  }

  dynamic _decode(http.Response r) {
    final body = r.body.isEmpty ? null : _tryJson(r.body);
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    throw ApiException(_errorText(body, r.statusCode), r.statusCode);
  }

  static dynamic _tryJson(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return s;
    }
  }

  static String _errorText(dynamic body, int code) {
    if (body is Map && body['detail'] != null) {
      final d = body['detail'];
      if (d is String) return d;
      if (d is Map && d['errors'] is List) return (d['errors'] as List).join('\n');
      if (d is List) {
        return d.map((e) => e is Map ? '${(e['loc'] as List?)?.last}: ${e['msg']}' : e.toString()).join('\n');
      }
      return d.toString();
    }
    return 'Request failed (HTTP $code)';
  }

  Map<String, String> get _json => {'Content-Type': 'application/json'};

  // ---- Health / dashboard ----
  Future<Map<String, dynamic>> health() async =>
      (await _send(() => _client.get(_u('/api/health')))) as Map<String, dynamic>;

  Future<DashboardStats> stats() async =>
      DashboardStats.fromJson(await _send(() => _client.get(_u('/api/dashboard/stats'))) as Map<String, dynamic>);

  Future<Map<String, dynamic>> hardwareStatus() async =>
      (await _send(() => _client.get(_u('/api/hardware/status')))) as Map<String, dynamic>;

  Future<void> hardwareCommand(String cmd) async =>
      _send(() => _client.post(_u('/api/hardware/command'), headers: _json, body: jsonEncode({'command': cmd})));

  // ---- Students ----
  Future<List<Student>> students({String? search}) async {
    final q = (search == null || search.isEmpty) ? null : {'search': search};
    final data = await _send(() => _client.get(_u('/api/students', q))) as List;
    return data.map((e) => Student.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Student> createStudent(String code, String name) async =>
      Student.fromJson(await _send(() => _client.post(_u('/api/students'),
          headers: _json, body: jsonEncode({'student_code': code, 'full_name': name}))) as Map<String, dynamic>);

  Future<Student> updateStudent(int id, String code, String name) async =>
      Student.fromJson(await _send(() => _client.put(_u('/api/students/$id'),
          headers: _json, body: jsonEncode({'student_code': code, 'full_name': name}))) as Map<String, dynamic>);

  Future<void> deleteStudent(int id) async => _send(() => _client.delete(_u('/api/students/$id')));

  // ---- Exams ----
  Future<List<Exam>> exams() async {
    final data = await _send(() => _client.get(_u('/api/exams'))) as List;
    return data.map((e) => Exam.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Exam> saveExam({int? id, required Map<String, dynamic> body}) async {
    final r = await _send(() => id == null
        ? _client.post(_u('/api/exams'), headers: _json, body: jsonEncode(body))
        : _client.put(_u('/api/exams/$id'), headers: _json, body: jsonEncode(body)));
    return Exam.fromJson(r as Map<String, dynamic>);
  }

  Future<void> deleteExam(int id) async => _send(() => _client.delete(_u('/api/exams/$id')));

  Future<Map<int, String>> answerKey(int examId) async {
    final r = await _send(() => _client.get(_u('/api/exams/$examId/answer-key'))) as Map<String, dynamic>;
    final a = r['answers'] as Map<String, dynamic>;
    return a.map((k, v) => MapEntry(int.parse(k), v as String));
  }

  Future<void> saveAnswerKey(int examId, Map<int, String> answers) async =>
      _send(() => _client.post(_u('/api/exams/$examId/answer-key'),
          headers: _json, body: jsonEncode({'answers': answers.map((k, v) => MapEntry(k.toString(), v))})));

  // ---- Grading ----
  Future<SubmissionResult> scan({required File image, required int examId, int? studentId}) async {
    final req = http.MultipartRequest('POST', _u('/api/grading/scan'))
      ..fields['exam_id'] = examId.toString()
      ..files.add(await http.MultipartFile.fromPath('image', image.path, filename: 'sheet.jpg'));
    if (studentId != null) req.fields['student_id'] = studentId.toString();
    http.Response r;
    try {
      r = await http.Response.fromStream(await _client.send(req).timeout(_scanTimeout));
    } on TimeoutException {
      throw ApiException('Upload timed out. Check Wi-Fi and the backend.');
    } on SocketException catch (e) {
      throw ApiException('Cannot reach server at ${baseUrlProvider()}: ${e.message}');
    }
    return SubmissionResult.fromJson(_decode(r) as Map<String, dynamic>);
  }

  Future<List<SubmissionResult>> results({int? examId, int? studentId}) async {
    final q = <String, String>{};
    if (examId != null) q['exam_id'] = '$examId';
    if (studentId != null) q['student_id'] = '$studentId';
    final data = await _send(() => _client.get(_u('/api/grading/results', q.isEmpty ? null : q))) as List;
    return data.map((e) => SubmissionResult.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<SubmissionResult> result(int id) async =>
      SubmissionResult.fromJson(await _send(() => _client.get(_u('/api/grading/results/$id'))) as Map<String, dynamic>);

  /// Teacher review: set what the student actually marked (null = blank).
  Future<SubmissionResult> overrideAnswer(int resultId, int question, String? selected) async =>
      SubmissionResult.fromJson(await _send(() => _client.patch(_u('/api/grading/results/$resultId/answers/$question'),
          headers: _json, body: jsonEncode({'selected_answer': selected}))) as Map<String, dynamic>);

  Future<void> deleteResult(int id) async => _send(() => _client.delete(_u('/api/grading/results/$id')));

  Uri reportPdfUri(int id) => _u('/api/grading/results/$id/report.pdf');
  Uri templatePdfUri() => _u('/api/template/sheet.pdf');
}
