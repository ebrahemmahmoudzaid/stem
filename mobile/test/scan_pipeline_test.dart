import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/data/repository.dart';
import 'package:smartgrade/models/models.dart';
import 'package:smartgrade/scan/scan_pipeline.dart';
import 'package:smartgrade/services/pi_connection_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

/// Any attempt to use the network (HTTP / backend) fails, like a phone with no internet.
class NoInternet extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw const SocketException('No internet (simulated): network access is not allowed in offline tests');
}

void main() {
  late Directory tmp;
  late LocalRepository repo;
  late Database db;
  late Exam exam;
  late Student sara;
  late Map<String, dynamic> sample;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('sg_scan_');
    (repo, db) = await openRepo('${tmp.path}/sg.db');
    sample = fixture('_sample_exam.json');
    final st = sample['student'] as Map<String, dynamic>;
    sara = await repo.createStudent(st['student_code'] as String, st['full_name'] as String);
    final e = sample['exam'] as Map<String, dynamic>;
    exam = await repo.saveExam(body: e);
    final key = (sample['answer_key'] as List).cast<String>();
    await repo.saveAnswerKey(exam.id, {for (var i = 0; i < key.length; i++) i + 1: key[i]});
    exam = (await repo.examById(exam.id))!;
  });

  tearDown(() async {
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  ScanPipeline pipelineWith(FixtureOmr omr) =>
      ScanPipeline(repo: repo, omr: omr, storageDir: () async => tmp);

  File sheet(String name) => File('../sample_data/answer_sheets/$name');

  test('Conflicting student IDs cannot create a grade', () async {
    final other = await repo.createStudent('555555','Different student');
    await expectLater(pipelineWith(FixtureOmr(next: 'sheet_01_perfect')).run(
      image: sheet('sheet_01_perfect.jpg'), exam: exam, studentId: other.id),
      throwsA(isA<ScanException>()));
    expect(await repo.results(),isEmpty);
  });

  test('Changing a graded key requires a new exam', () async {
    await pipelineWith(FixtureOmr(next:'sheet_01_perfect')).run(
      image: sheet('sheet_01_perfect.jpg'), exam: exam, studentId: sara.id);
    final original = await repo.answerKey(exam.id);
    await expectLater(repo.saveAnswerKey(exam.id,{...original,1:'D'}),throwsA(isA<RepoException>()));
    expect(await repo.answerKey(exam.id),original);
  });

  test('SCENARIOS 3, 7, 8, 10: offline end-to-end on all sample sheets (no internet, no backend)', () async {
    final expected = (sample['expected_results'] as Map).cast<String, dynamic>();
    await HttpOverrides.runZoned(() async {
      // sanity: the network really is unavailable in this zone
      expect(() => HttpClient(), throwsA(isA<SocketException>()));
      final omr = FixtureOmr();
      final p = pipelineWith(omr);
      for (final name in expected.keys) {
        omr.next = name.replaceAll('.jpg', '');
        final stages = <ScanStage>[];
        final r = await p.run(image: sheet(name), exam: exam, studentId: sara.id, onStage: stages.add);
        final exp = expected[name] as Map<String, dynamic>;
        expect([r.correct, r.wrong, r.unanswered, r.review, r.percentage],
            [exp['correct'], exp['wrong'], exp['unanswered'], exp['needs_review'], exp['percentage']],
            reason: name);
        expect(stages.last, ScanStage.done);
        expect(File(r.imagePath).existsSync(), isTrue, reason: 'image stored on device');
        expect(r.imagePath, startsWith('${tmp.path}${Platform.pathSeparator}scans${Platform.pathSeparator}'));
      }
      // SCENARIO 10 detail: multiple + partial marks flagged, never invented
      final multi = (await repo.results()).firstWhere((s) => s.review == 3);
      final full = await repo.result(multi.id);
      final byQ = {for (final a in full.answers) a.questionNumber: a};
      expect(byQ[2]!.status, 'needs_review');
      expect(byQ[2]!.selectedAnswer, 'A/C');
      expect(byQ[9]!.selectedAnswer, 'A/B/D');
      expect(byQ[5]!.status, 'needs_review');
      // partial mark: shown to the teacher as a hint ("A?"), flagged, and NOT counted as an answer
      expect(byQ[5]!.selectedAnswer, 'A?');
      expect(full.correct, 15, reason: 'Q5 (key A) must not be counted correct');
      expect(byQ[14]!.status, 'unanswered');
    }, createHttpClient: NoInternet().createHttpClient);
    expect((await repo.stats()).totalSubmissions, 5);
  });

  test('student is identified from the sheet Student ID when none is selected', () async {
    final r = await pipelineWith(FixtureOmr(next: 'sheet_01_perfect'))
        .run(image: sheet('sheet_01_perfect.jpg'), exam: exam);
    expect(r.studentCode, '202401');
    expect(r.percentage, 100.0);
  });

  test('unregistered Student ID -> clear error, image kept for retry', () async {
    await repo.deleteStudent(sara.id);
    try {
      await pipelineWith(FixtureOmr(next: 'sheet_01_perfect')).run(image: sheet('sheet_01_perfect.jpg'), exam: exam);
      fail('should throw');
    } on ScanException catch (e) {
      expect(e.message, contains('202401'));
      expect(File(e.keptImagePath!).existsSync(), isTrue);
    }
  });

  test('OMR failure (no markers) keeps the captured image; nothing half-saved', () async {
    try {
      await pipelineWith(FixtureOmr(failWith: 'Could not find the 4 corner markers (found 0).'))
          .run(image: sheet('sheet_01_perfect.jpg'), exam: exam, studentId: sara.id);
      fail('should throw');
    } on ScanException catch (e) {
      expect(e.message, contains('corner markers'));
      expect(File(e.keptImagePath!).existsSync(), isTrue);
    }
    expect(await repo.results(), isEmpty);
  });

  test('SCENARIO 5: Raspberry Pi disconnects DURING scanning - processing continues, result saved', () async {
    final fake = await FakePi().start();
    final pi = PiConnectionManager();
    await pi.configure(PiConfig(
        enabled: true, host: '127.0.0.1', port: fake.port, retryInterval: const Duration(seconds: 30)));
    expect(pi.mode, OperatingMode.piConnected);

    final omr = FixtureOmr(next: 'sheet_02_mixed_80', delay: const Duration(milliseconds: 400));
    final scan = pipelineWith(omr).run(image: sheet('sheet_02_mixed_80.jpg'), exam: exam, studentId: sara.id, source: 'auto');
    await waitFor(() => omr.calls.isNotEmpty); // OMR is running...
    await fake.powerOff(); // ...and the Pi dies
    final r = await scan;
    await waitFor(() => pi.state == PiLinkState.disconnected);
    expect(pi.mode, OperatingMode.piDisconnected);
    expect(r.percentage, 80.0);
    expect(r.source, 'auto');
    expect((await repo.result(r.id)).answers.length, 20);
    pi.dispose();
  });

  test('SCENARIOS 2 & 6: Pi enabled but unreachable - camera scanning works in Mobile-Only Mode', () async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    final pi = PiConnectionManager();
    await pi.configure(PiConfig(enabled: true, host: '127.0.0.1', port: port, retryInterval: const Duration(seconds: 30)));
    expect(pi.mode, OperatingMode.piDisconnected);
    final r = await pipelineWith(FixtureOmr(next: 'sheet_04_photo_perspective'))
        .run(image: sheet('sheet_04_photo_perspective.jpg'), exam: exam, studentId: sara.id);
    expect(r.score, '16/20');
    pi.dispose();
  });

  test('SCENARIO 1: with the Pi connected, PAPER_DETECTED arrives and scanning works', () async {
    final fake = await FakePi().start();
    final pi = PiConnectionManager();
    final got = Completer<Map<String, dynamic>>();
    pi.events.listen((e) {
      if (e['event'] == 'PAPER_DETECTED' && !got.isCompleted) got.complete(e);
    });
    await pi.configure(PiConfig(enabled: true, host: '127.0.0.1', port: fake.port));
    await waitFor(() => fake.sockets.isNotEmpty);
    fake.send({'event': 'PAPER_DETECTED', 'distance_cm': 7.5});
    expect((await got.future.timeout(const Duration(seconds: 3)))['distance_cm'], 7.5);
    final r = await pipelineWith(FixtureOmr(next: 'sheet_05_upside_down'))
        .run(image: sheet('sheet_05_upside_down.jpg'), exam: exam, studentId: sara.id, source: 'auto');
    expect(r.percentage, 100.0);
    pi.dispose();
    await fake.powerOff();
  });
}
