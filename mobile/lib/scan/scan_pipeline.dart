import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/repository.dart';
import '../grading/grading_service.dart';
import '../models/models.dart';
import '../omr/omr_service.dart';

enum ScanStage { saving, detecting, reading, grading, storing, done }

extension ScanStageText on ScanStage {
  String get label => switch (this) {
        ScanStage.saving => 'Saving image to device',
        ScanStage.detecting => 'Detecting sheet, markers & perspective (OpenCV)',
        ScanStage.reading => 'Reading bubbles',
        ScanStage.grading => 'Grading against answer key',
        ScanStage.storing => 'Saving result to local database',
        ScanStage.done => 'Done',
      };
}

class ScanException implements Exception {
  final String message;

  /// The captured image is kept on the device even when processing fails,
  /// so the user can retry without re-taking the photo.
  final String? keptImagePath;

  ScanException(this.message, {this.keptImagePath});

  @override
  String toString() => message;
}

/// Complete offline scan: image -> on-device OMR -> grading -> SQLite.
/// Needs no network, backend or Raspberry Pi.
class ScanPipeline {
  ScanPipeline({required this.repo, required this.omr, required this.storageDir});

  final LocalRepository repo;
  final OmrProcessor omr;
  final Future<Directory> Function() storageDir;

  /// Copies [source] into the app's private scans folder (unless it is
  /// already there) and returns the stored path.
  Future<String> keepImage(File source) async {
    final dir = Directory(p.join((await storageDir()).path, 'scans'));
    await dir.create(recursive: true);
    if (p.isWithin(dir.path, source.path)) return source.path;
    final ext = p.extension(source.path).isEmpty ? '.jpg' : p.extension(source.path);
    final dest = p.join(dir.path, 'scan_${DateTime.now().millisecondsSinceEpoch}$ext');
    return (await source.copy(dest)).path;
  }

  Future<SubmissionResult> run({
    required File image,
    required Exam exam,
    int? studentId,
    String source = 'manual',
    void Function(ScanStage stage)? onStage,
  }) async {
    onStage?.call(ScanStage.saving);
    final String stored;
    try {
      stored = await keepImage(image);
    } catch (e) {
      throw ScanException('Could not save the image on the device: $e');
    }

    final key = await repo.answerKey(exam.id);
    if (key.length < exam.totalQuestions) {
      throw ScanException("Exam '${exam.title}' has no complete answer key yet", keptImagePath: stored);
    }

    onStage?.call(ScanStage.detecting);
    final OmrResult omrResult;
    try {
      omrResult = await omr.process(stored,
          numQuestions: exam.totalQuestions,
          choicesCount: exam.choicesCount,
          previewPath: p.join(p.dirname(stored), '${p.basenameWithoutExtension(stored)}_rectified.jpg'));
    } on OmrFailure catch (e) {
      throw ScanException('Sheet processing failed: ${e.message}', keptImagePath: stored);
    }
    onStage?.call(ScanStage.reading);

    Student? student;
    if (studentId != null) {
      student = await repo.studentById(studentId);
      if (student == null) throw ScanException('Selected student no longer exists', keptImagePath: stored);
    } else if (omrResult.studentId.value != null) {
      student = await repo.studentByCode(omrResult.studentId.value!);
      if (student == null) {
        throw ScanException(
            "Student ID '${omrResult.studentId.value}' read from the sheet is not registered. "
            'Add the student or select one manually.',
            keptImagePath: stored);
      }
    } else {
      throw ScanException('No student selected and the Student ID bubbles could not be read. Select the student.',
          keptImagePath: stored);
    }

    onStage?.call(ScanStage.grading);
    final graded = grade(omrResult.questions.map((q) => q.toExtracted()).toList(), key, exam.totalQuestions);
    final warnings = [...omrResult.warnings];
    if (omrResult.studentId.value != null && omrResult.studentId.value != student.studentCode) {
      throw ScanException('Sheet Student ID ${omrResult.studentId.value} differs from selected student ${student.studentCode}', keptImagePath: stored);
    }
    final sheetExam = int.tryParse(omrResult.examId.value ?? '');
    if (sheetExam != null && sheetExam != exam.id) {
      throw ScanException('Sheet Exam ID ${omrResult.examId.value} differs from selected exam ${exam.id}', keptImagePath: stored);
    }

    onStage?.call(ScanStage.storing);
    final id = await repo.saveSubmission(
      studentId: student.id,
      examId: exam.id,
      result: graded,
      imagePath: stored,
      previewPath: omrResult.previewPath,
      warnings: warnings,
      source: source,
    );
    onStage?.call(ScanStage.done);
    return repo.result(id);
  }
}
