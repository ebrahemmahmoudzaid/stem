/// Grading engine - independent of OMR (port of backend grading_service.py).
///
/// * correct      : exactly one confident mark equal to the key
/// * wrong        : exactly one confident mark different from the key
/// * unanswered   : no mark
/// * needs_review : multiple marks, partial marks or low confidence - never
///                  counted as correct until a teacher resolves it
/// Percentage = correct / totalQuestions * 100
library;

const double lowConfidence = 0.55;

class ExtractedAnswer {
  final int questionNumber;
  final String? selected;
  final String status; // answered | blank | multiple | needs_review
  final double confidence;
  final List<String> marked;

  const ExtractedAnswer(this.questionNumber, this.selected,
      {this.status = 'answered', this.confidence = 1.0, this.marked = const []});
}

class QuestionResult {
  final int questionNumber;
  final String? selectedAnswer;
  final String? correctAnswer;
  final String status;
  final double confidence;

  const QuestionResult(this.questionNumber, this.selectedAnswer, this.correctAnswer, this.status, this.confidence);
}

class GradeResult {
  final int totalQuestions;
  final int correct;
  final int wrong;
  final int unanswered;
  final int needsReview;
  final double percentage;
  final List<QuestionResult> details;

  const GradeResult(
      this.totalQuestions, this.correct, this.wrong, this.unanswered, this.needsReview, this.percentage, this.details);

  String get score => '$correct/$totalQuestions';
}

double _round(double v, int places) {
  final f = places == 2 ? 100.0 : 1000.0;
  return (v * f).roundToDouble() / f;
}

double percentageOf(int correct, int total) => total == 0 ? 0.0 : _round(correct / total * 100.0, 2);

GradeResult grade(List<ExtractedAnswer> extracted, Map<int, String> answerKey, int totalQuestions,
    {double lowConf = lowConfidence}) {
  if (totalQuestions < 1) throw ArgumentError('totalQuestions must be >= 1');
  final byQ = {for (final e in extracted) e.questionNumber: e};
  final details = <QuestionResult>[];
  var c = 0, w = 0, u = 0, r = 0;
  for (var q = 1; q <= totalQuestions; q++) {
    final key = answerKey[q];
    final e = byQ[q];
    String status;
    String? sel;
    double conf;
    if (e == null || e.status == 'blank' || (e.status == 'answered' && (e.selected == null || e.selected!.isEmpty))) {
      status = 'unanswered';
      sel = null;
      conf = e?.confidence ?? 0.0;
      u++;
    } else if (e.status == 'multiple' || e.status == 'needs_review' || e.confidence < lowConf) {
      status = 'needs_review';
      sel = e.marked.isNotEmpty ? e.marked.join('/') : e.selected;
      conf = e.confidence;
      r++;
    } else if (key == null) {
      status = 'needs_review';
      sel = e.selected;
      conf = e.confidence;
      r++;
    } else if (e.selected == key) {
      status = 'correct';
      sel = e.selected;
      conf = e.confidence;
      c++;
    } else {
      status = 'wrong';
      sel = e.selected;
      conf = e.confidence;
      w++;
    }
    details.add(QuestionResult(q, sel, key, status, _round(conf, 3)));
  }
  return GradeResult(totalQuestions, c, w, u, r, percentageOf(c, totalQuestions), details);
}

/// Status of a question whose answer is known for certain (teacher review).
String statusFor(String? selected, String? correct) {
  if (selected == null || selected.isEmpty) return 'unanswered';
  return selected == correct ? 'correct' : 'wrong';
}
