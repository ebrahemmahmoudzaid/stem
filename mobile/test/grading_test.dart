import 'package:flutter_test/flutter_test.dart';
import 'package:smartgrade/grading/grading_service.dart';

const key = {1: 'A', 2: 'B', 3: 'C', 4: 'D', 5: 'A'};

void main() {
  test('all correct', () {
    final r = grade([for (final e in key.entries) ExtractedAnswer(e.key, e.value)], key, 5);
    expect([r.correct, r.wrong, r.unanswered, r.needsReview, r.percentage], [5, 0, 0, 0, 100.0]);
    expect(r.score, '5/5');
  });

  test('spec example: 16 correct, 3 wrong, 1 blank = 80%', () {
    final k = {for (var q = 1; q <= 20; q++) q: 'A'};
    final ex = [
      for (var q = 1; q <= 16; q++) ExtractedAnswer(q, 'A'),
      for (final q in [17, 18, 19]) ExtractedAnswer(q, 'B'),
      const ExtractedAnswer(20, null, status: 'blank'),
    ];
    final r = grade(ex, k, 20);
    expect([r.correct, r.wrong, r.unanswered, r.percentage], [16, 3, 1, 80.0]);
  });

  test('empty answers are unanswered, never correct', () {
    final r = grade([], key, 5);
    expect(r.unanswered, 5);
    expect(r.correct, 0);
    expect(r.details.every((d) => d.status == 'unanswered' && d.selectedAnswer == null), isTrue);
  });

  test('multiple marks -> needs review, never correct', () {
    final r = grade([const ExtractedAnswer(1, null, status: 'multiple', confidence: 0.9, marked: ['A', 'C'])], key, 1);
    expect(r.needsReview, 1);
    expect(r.correct, 0);
    expect(r.details.single.selectedAnswer, 'A/C');
  });

  test('uncertain (low confidence or partial) -> needs review', () {
    expect(grade([const ExtractedAnswer(1, 'A', confidence: 0.3)], key, 1).needsReview, 1);
    final r = grade([const ExtractedAnswer(1, null, status: 'needs_review', confidence: 0.4, marked: ['A?'])], key, 1);
    expect(r.needsReview, 1);
    expect(r.details.single.selectedAnswer, 'A?');
  });

  test('only the exam question count is graded', () {
    final r = grade([for (var q = 1; q <= 100; q++) ExtractedAnswer(q, 'A')], {for (var q = 1; q <= 100; q++) q: 'A'}, 30);
    expect(r.totalQuestions, 30);
    expect(r.details.length, 30);
  });

  test('statusFor + invalid total', () {
    expect(statusFor(null, 'A'), 'unanswered');
    expect(statusFor('A', 'A'), 'correct');
    expect(statusFor('B', 'A'), 'wrong');
    expect(() => grade([], {}, 0), throwsArgumentError);
  });
}
