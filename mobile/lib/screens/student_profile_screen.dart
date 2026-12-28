import 'package:flutter/material.dart';

import '../models/models.dart';
import '../papers/screen.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Displays an individual student's offline SQLite exam history and performance
/// analytics linked directly from scanned QR exam papers.
class StudentProfileScreen extends StatefulWidget {
  const StudentProfileScreen({super.key, required this.student});
  final Student student;

  @override
  State<StudentProfileScreen> createState() => _StudentProfileScreenState();
}

class _StudentProfileScreenState extends State<StudentProfileScreen> {
  StudentPerformance? _perf;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final p = await services.repo.studentPerformance(widget.student.id);
      if (mounted) {
        setState(() {
          _perf = p;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.student.fullName)),
      body: _loading && _perf == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _perf == null
              ? ErrorView(message: _error!, onRetry: _load)
              : _body(_perf!),
    );
  }

  Widget _body(StudentPerformance perf) {
    final avgColor = SGColors.forPercentage(perf.overallAverage);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SGCard(
            color: SGColors.primary,
            child: Row(children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: SGColors.secondary,
                child: Text(
                  perf.student.fullName.isNotEmpty
                      ? perf.student.fullName[0].toUpperCase()
                      : '?',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: SGColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      perf.student.fullName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Student ID: ${perf.student.studentCode}',
                      style: const TextStyle(color: SGColors.secondary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${perf.completedExams} completed • ${perf.pendingExams} pending',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.4,
            children: [
              StatCard(
                label: 'Overall Average',
                value: perf.completedExams == 0
                    ? '—'
                    : '${perf.overallAverage.toStringAsFixed(1)}%',
                icon: Icons.trending_up,
                color: perf.completedExams == 0 ? SGColors.unanswered : avgColor,
              ),
              StatCard(
                label: 'Completed Exams',
                value: '${perf.completedExams}/${perf.assignedExams}',
                icon: Icons.task_alt,
                color: SGColors.correct,
              ),
              StatCard(
                label: 'MCQ Average (Offline)',
                value: perf.mcqAverage == null
                    ? '—'
                    : '${perf.mcqAverage!.toStringAsFixed(1)}%',
                icon: Icons.check_circle_outline,
                color: SGColors.primary,
              ),
              StatCard(
                label: 'Essay Average (AI)',
                value: perf.essayAverage == null
                    ? '—'
                    : '${perf.essayAverage!.toStringAsFixed(1)}%',
                icon: Icons.auto_awesome,
                color: SGColors.secondary,
              ),
            ],
          ),
          if (perf.subjects.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'Subject performance',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SGCard(
              child: Column(children: [
                for (final sub in perf.subjects)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                            child: Text(
                              '${sub.subject} (${sub.completedExams} exam${sub.completedExams == 1 ? '' : 's'})',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            '${sub.averagePercentage.toStringAsFixed(1)}%',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: SGColors.forPercentage(sub.averagePercentage),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: (sub.averagePercentage / 100).clamp(0.0, 1.0),
                          color: SGColors.forPercentage(sub.averagePercentage),
                          backgroundColor: SGColors.tint(
                            SGColors.forPercentage(sub.averagePercentage),
                            0.14,
                          ),
                          minHeight: 7,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ],
                    ),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            'Exam history',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (perf.history.isEmpty)
            const EmptyView(
              icon: Icons.history,
              message: 'No exams assigned to this student yet.',
            ),
          for (final exam in perf.history)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SGCard(
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StudentPaperResultScreen(
                        paperId: exam.paperId,
                        studentId: perf.student.id,
                      ),
                    ),
                  );
                  await _load();
                },
                child: Row(children: [
                  CircleAvatar(
                    backgroundColor: SGColors.tint(
                      exam.status == 'complete'
                          ? SGColors.forPercentage(exam.percentage)
                          : SGColors.review,
                      0.15,
                    ),
                    child: Text(
                      exam.status == 'complete' ? '${exam.percentage.round()}%' : '…',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: exam.status == 'complete'
                            ? SGColors.forPercentage(exam.percentage)
                            : SGColors.review,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(exam.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                          '${exam.subject} • Pages ${exam.scannedPages}/${exam.totalPages}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        Text(
                          _statusLabel(exam),
                          style: TextStyle(
                            fontSize: 12,
                            color: exam.status == 'complete'
                                ? SGColors.correct
                                : SGColors.review,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${exam.totalScore}/${exam.maxScore}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ]),
              ),
            ),
        ],
      ),
    );
  }

  static String _statusLabel(StudentExamSummary exam) {
    return switch (exam.status) {
      'complete' => 'Complete',
      'missing_pages' => 'Missing page(s): ${exam.missingPages.join(", ")}',
      'waiting_ai' => 'Waiting for AI essay grading (${exam.pendingAi})',
      'needs_review' => '${exam.pendingMcqReview} MCQ double/ambiguous mark(s) need review',
      _ => exam.status,
    };
  }
}
