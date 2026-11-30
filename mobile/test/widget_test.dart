import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/models/models.dart';
import 'package:smartgrade/services/settings_service.dart';

void main() {
  test('backend URL normalization never yields an unusable URL', () {
    expect(SettingsService.normalizeUrl('192.168.1.20'), 'http://192.168.1.20:8000');
    expect(SettingsService.normalizeUrl('192.168.1.20:9000/'), 'http://192.168.1.20:9000');
    expect(SettingsService.normalizeUrl('http://10.0.0.5:8000'), 'http://10.0.0.5:8000');
  });

  test('SubmissionResult parses the backend scan response', () {
    final r = SubmissionResult.fromJson({
      'id': 1,
      'student_id': 2,
      'exam_id': 3,
      'student_code': '202401',
      'student_name': 'Sara Ahmed',
      'exam_title': 'Quiz',
      'total_questions': 2,
      'correct_count': 1,
      'wrong_count': 0,
      'unanswered_count': 0,
      'review_count': 1,
      'percentage': 50.0,
      'score': '1/2',
      'warnings': [],
      'created_at': '2026-01-01T10:00:00Z',
      'answers': [
        {'question_number': 1, 'selected_answer': 'A', 'correct_answer': 'A', 'status': 'correct', 'confidence': 1.0},
        {
          'question_number': 2,
          'selected_answer': 'A/C',
          'correct_answer': 'B',
          'status': 'needs_review',
          'confidence': 0.9
        },
      ],
    });
    expect(r.answers.length, 2);
    expect(r.answers[1].status, 'needs_review');
    expect(r.percentage, 50.0);
  });

  test('Exam choices follow choices_count', () {
    final e = Exam.fromJson({'id': 1, 'title': 't', 'total_questions': 5, 'choices_count': 3});
    expect(e.choices, ['A', 'B', 'C']);
  });

  test('manual review flag and choices_count are parsed', () {
    final a = AnswerDetail.fromJson({
      'question_number': 3,
      'selected_answer': 'B',
      'correct_answer': 'B',
      'status': 'correct',
      'confidence': 1.0,
      'manually_reviewed': true
    });
    expect(a.manuallyReviewed, isTrue);
    final old = AnswerDetail.fromJson({
      'question_number': 3,
      'selected_answer': null,
      'correct_answer': 'B',
      'status': 'unanswered',
      'confidence': 0.0
    });
    expect(old.manuallyReviewed, isFalse);
  });
}
