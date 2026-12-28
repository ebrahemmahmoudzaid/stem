class Student {
  final int id;
  final String studentCode;
  final String fullName;

  Student({required this.id, required this.studentCode, required this.fullName});

  factory Student.fromJson(Map<String, dynamic> j) => Student(
        id: j['id'] as int,
        studentCode: j['student_code'] as String,
        fullName: j['full_name'] as String,
      );
}

class StudentSummary {
  final Student student;
  final int assignedExams;
  final int completedExams;
  final double? averagePercentage;

  const StudentSummary({
    required this.student,
    required this.assignedExams,
    required this.completedExams,
    this.averagePercentage,
  });
}

class StudentExamSummary {
  final int paperId;
  final String title;
  final String subject;
  final String createdAt;
  final int totalPages;
  final int scannedPages;
  final List<int> missingPages;
  final int totalQuestions;
  final int gradedQuestions;
  final double mcqScore;
  final double mcqMax;
  final double essayScore;
  final double essayMax;
  final double totalScore;
  final double maxScore;
  final double percentage;
  final int pendingMcqReview;
  final int pendingAi;
  final String status; // complete | missing_pages | waiting_ai | needs_review

  const StudentExamSummary({
    required this.paperId,
    required this.title,
    required this.subject,
    required this.createdAt,
    required this.totalPages,
    required this.scannedPages,
    required this.missingPages,
    required this.totalQuestions,
    required this.gradedQuestions,
    required this.mcqScore,
    required this.mcqMax,
    required this.essayScore,
    required this.essayMax,
    required this.totalScore,
    required this.maxScore,
    required this.percentage,
    required this.pendingMcqReview,
    required this.pendingAi,
    required this.status,
  });
}

class SubjectPerformance {
  final String subject;
  final int completedExams;
  final double totalScore;
  final double maxScore;
  final double averagePercentage;

  const SubjectPerformance({
    required this.subject,
    required this.completedExams,
    required this.totalScore,
    required this.maxScore,
    required this.averagePercentage,
  });
}

class StudentPerformance {
  final Student student;
  final int assignedExams;
  final int completedExams;
  final int pendingExams;
  final double overallAverage;
  final double? mcqAverage;
  final double? essayAverage;
  final List<SubjectPerformance> subjects;
  final List<StudentExamSummary> history;

  const StudentPerformance({
    required this.student,
    required this.assignedExams,
    required this.completedExams,
    required this.pendingExams,
    required this.overallAverage,
    this.mcqAverage,
    this.essayAverage,
    required this.subjects,
    required this.history,
  });
}

class PendingMcqReview {
  final int paperId;
  final String paperTitle;
  final String subject;
  final int studentId;
  final String studentCode;
  final String studentName;
  final int questionIndex;
  final String prompt;
  final List<String> options;
  final String correctAnswer;
  final int marks;
  final String transcript;
  final String explanation;

  const PendingMcqReview({
    required this.paperId,
    required this.paperTitle,
    required this.subject,
    required this.studentId,
    required this.studentCode,
    required this.studentName,
    required this.questionIndex,
    required this.prompt,
    required this.options,
    required this.correctAnswer,
    required this.marks,
    required this.transcript,
    required this.explanation,
  });
}

class ExamHistoryItem {
  final int paperId;
  final String paperTitle;
  final String subject;
  final String createdAt;
  final int studentId;
  final String studentCode;
  final String studentName;
  final int totalPages;
  final int scannedPages;
  final List<int> missingPages;
  final double totalScore;
  final double maxScore;
  final double percentage;
  final int pendingMcqReview;
  final int pendingAi;
  final String status;

  const ExamHistoryItem({
    required this.paperId,
    required this.paperTitle,
    required this.subject,
    required this.createdAt,
    required this.studentId,
    required this.studentCode,
    required this.studentName,
    required this.totalPages,
    required this.scannedPages,
    required this.missingPages,
    required this.totalScore,
    required this.maxScore,
    required this.percentage,
    required this.pendingMcqReview,
    required this.pendingAi,
    required this.status,
  });
}

class DashboardStats {
  final int totalStudents;
  final int totalExams;
  final int completedPapers;
  final double averageScore;
  final int pendingMcqReview;
  final int pendingAi;

  const DashboardStats({
    required this.totalStudents,
    required this.totalExams,
    required this.completedPapers,
    required this.averageScore,
    this.pendingMcqReview = 0,
    this.pendingAi = 0,
  });
}
