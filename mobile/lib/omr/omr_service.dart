import 'package:flutter/services.dart';

import '../grading/grading_service.dart';

/// Result of reading one sheet on the device (OpenCV, Java OmrEngine).
class OmrQuestion {
  final int questionNumber;
  final String? selected;
  final String status; // answered | blank | multiple | needs_review
  final double confidence;
  final List<double> fillRatios;
  final List<String> marked;

  OmrQuestion(this.questionNumber, this.selected, this.status, this.confidence, this.fillRatios, this.marked);

  factory OmrQuestion.fromMap(Map m) => OmrQuestion(
        (m['question_number'] as num).toInt(),
        m['selected'] as String?,
        m['status'] as String,
        (m['confidence'] as num).toDouble(),
        ((m['fill_ratios'] ?? const []) as List).map((e) => (e as num).toDouble()).toList(),
        ((m['marked'] ?? const []) as List).map((e) => e.toString()).toList(),
      );

  ExtractedAnswer toExtracted() =>
      ExtractedAnswer(questionNumber, selected, status: status, confidence: confidence, marked: marked);
}

class OmrIdReading {
  final String? value;
  final bool confident;

  const OmrIdReading(this.value, this.confident);

  factory OmrIdReading.fromMap(Map? m) =>
      m == null ? const OmrIdReading(null, false) : OmrIdReading(m['value'] as String?, (m['confident'] ?? false) as bool);
}

class OmrResult {
  final List<OmrQuestion> questions;
  final OmrIdReading studentId;
  final OmrIdReading examId;
  final List<String> warnings;
  final String classifier;
  final int elapsedMs;
  final String? previewPath;

  OmrResult(this.questions, this.studentId, this.examId, this.warnings, this.classifier, this.elapsedMs,
      this.previewPath);

  factory OmrResult.fromMap(Map m) => OmrResult(
        ((m['questions'] ?? const []) as List).map((e) => OmrQuestion.fromMap(e as Map)).toList(),
        OmrIdReading.fromMap(m['student_id'] as Map?),
        OmrIdReading.fromMap(m['exam_id'] as Map?),
        ((m['warnings'] ?? const []) as List).map((e) => e.toString()).toList(),
        (m['classifier'] ?? 'unknown') as String,
        ((m['elapsed_ms'] ?? 0) as num).toInt(),
        m['preview_path'] as String?,
      );
}

class OmrFailure implements Exception {
  final String message;
  OmrFailure(this.message);
  @override
  String toString() => message;
}

/// Anything that can read a sheet image. The app uses [NativeOmrProcessor];
/// tests inject fakes.
abstract class OmrProcessor {
  Future<OmrResult> process(String imagePath,
      {required int numQuestions, required int choicesCount, String? previewPath});

  Future<Map<String, dynamic>> status();
}

/// Calls the on-device OpenCV engine (MainActivity.kt -> OmrEngine.java)
/// through a MethodChannel. Runs entirely offline.
class NativeOmrProcessor implements OmrProcessor {
  static const channel = MethodChannel('smartgrade/omr');

  @override
  Future<OmrResult> process(String imagePath,
      {required int numQuestions, required int choicesCount, String? previewPath}) async {
    try {
      final m = await channel.invokeMethod<Map>('processSheet', {
        'path': imagePath,
        'numQuestions': numQuestions,
        'choicesCount': choicesCount,
        if (previewPath != null) 'previewPath': previewPath,
      });
      if (m == null) throw OmrFailure('OMR engine returned no result');
      return OmrResult.fromMap(m);
    } on PlatformException catch (e) {
      throw OmrFailure(e.message ?? e.code);
    } on MissingPluginException {
      throw OmrFailure('On-device OMR engine is not available on this platform (Android only).');
    }
  }

  @override
  Future<Map<String, dynamic>> status() async {
    try {
      final m = await channel.invokeMethod<Map>('status');
      return Map<String, dynamic>.from(m ?? const {});
    } catch (e) {
      return {'opencv': false, 'error': e.toString()};
    }
  }
}
