class Student {
  final int id;
  final String studentCode;
  final String fullName;

  Student({required this.id, required this.studentCode, required this.fullName});

  factory Student.fromJson(Map<String, dynamic> j) =>
      Student(id: j['id'] as int, studentCode: j['student_code'] as String, fullName: j['full_name'] as String);
}

class Exam {
  final int id;
  final String title;
  final String subject;
  final String description;
  final int totalQuestions;
  final int choicesCount;
  final bool hasAnswerKey;

  Exam({
    required this.id,
    required this.title,
    required this.subject,
    required this.description,
    required this.totalQuestions,
    required this.choicesCount,
    required this.hasAnswerKey,
  });

  factory Exam.fromJson(Map<String, dynamic> j) => Exam(
        id: j['id'] as int,
        title: j['title'] as String,
        subject: (j['subject'] ?? '') as String,
        description: (j['description'] ?? '') as String,
        totalQuestions: j['total_questions'] as int,
        choicesCount: j['choices_count'] as int,
        hasAnswerKey: (j['has_answer_key'] ?? false) as bool,
      );

  List<String> get choices => const ['A', 'B', 'C', 'D'].sublist(0, choicesCount);
}

class AnswerDetail {
  final int questionNumber;
  final String? selectedAnswer;
  final String? correctAnswer;
  final String status;
  final double confidence;
  final bool manuallyReviewed;

  AnswerDetail({
    required this.questionNumber,
    required this.selectedAnswer,
    required this.correctAnswer,
    required this.status,
    required this.confidence,
    this.manuallyReviewed = false,
  });

  factory AnswerDetail.fromJson(Map<String, dynamic> j) => AnswerDetail(
        questionNumber: j['question_number'] as int,
        selectedAnswer: j['selected_answer'] as String?,
        correctAnswer: j['correct_answer'] as String?,
        status: j['status'] as String,
        confidence: (j['confidence'] as num).toDouble(),
        manuallyReviewed: (j['manually_reviewed'] ?? false) as bool,
      );
}

class SubmissionResult {
  final int id;
  final int studentId;
  final int examId;
  final String studentCode;
  final String studentName;
  final String examTitle;
  final int choicesCount;
  final int totalQuestions;
  final int correct;
  final int wrong;
  final int unanswered;
  final int review;
  final double percentage;
  final String score;
  final List<String> warnings;
  final DateTime createdAt;
  final List<AnswerDetail> answers;
  final String imagePath;
  final String? previewPath;
  final String source; // manual | auto (Raspberry Pi triggered) | gallery

  SubmissionResult({
    required this.id,
    required this.studentId,
    required this.examId,
    required this.studentCode,
    required this.studentName,
    required this.examTitle,
    this.choicesCount = 4,
    required this.totalQuestions,
    required this.correct,
    required this.wrong,
    required this.unanswered,
    required this.review,
    required this.percentage,
    required this.score,
    required this.warnings,
    required this.createdAt,
    required this.answers,
    this.imagePath = '',
    this.previewPath,
    this.source = 'manual',
  });

  factory SubmissionResult.fromJson(Map<String, dynamic> j) => SubmissionResult(
        id: j['id'] as int,
        studentId: j['student_id'] as int,
        examId: j['exam_id'] as int,
        studentCode: j['student_code'] as String,
        studentName: j['student_name'] as String,
        examTitle: j['exam_title'] as String,
        choicesCount: (j['choices_count'] ?? 4) as int,
        totalQuestions: j['total_questions'] as int,
        correct: j['correct_count'] as int,
        wrong: j['wrong_count'] as int,
        unanswered: j['unanswered_count'] as int,
        review: j['review_count'] as int,
        percentage: (j['percentage'] as num).toDouble(),
        score: j['score'] as String,
        warnings: ((j['warnings'] ?? []) as List).map((e) => e.toString()).toList(),
        createdAt: DateTime.tryParse(j['created_at'].toString())?.toLocal() ?? DateTime.now(),
        answers: ((j['answers'] ?? []) as List).map((e) => AnswerDetail.fromJson(e as Map<String, dynamic>)).toList(),
        imagePath: (j['image_path'] ?? '') as String,
        previewPath: j['preview_path'] as String?,
        source: (j['source'] ?? 'manual') as String,
      );

  int get reviewedCount => answers.where((a) => a.manuallyReviewed).length;
}

class DashboardStats {
  final int totalStudents;
  final int totalExams;
  final int totalSubmissions;
  final double averageScore;
  final int pendingReview; // submissions with questions still needing review

  DashboardStats(this.totalStudents, this.totalExams, this.totalSubmissions, this.averageScore,
      {this.pendingReview = 0});

  factory DashboardStats.fromJson(Map<String, dynamic> j) => DashboardStats(
        j['total_students'] as int,
        j['total_exams'] as int,
        j['total_submissions'] as int,
        (j['average_score'] as num).toDouble(),
      );
}
