import 'package:flutter/material.dart';

import '../models/models.dart';
import '../papers/screen.dart';
import '../papers/store.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.onNavigate});
  final void Function(int) onNavigate;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashboardStats? _stats;
  List<ExamHistoryItem> _recent = [];
  String? _error;
  bool _loading = true;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await services.repo.stats();
      final r = await services.repo.history();
      if (!mounted) {
        return;
      }
      setState(() {
        _stats = s;
        _recent = r.take(5).toList();
      });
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

  Future<void> _syncAi() async {
    if (_syncing) {
      return;
    }
    if (!await Remote.isConfigured()) {
      if (mounted) {
        await showRemoteAiDialog(context);
        await _load();
      }
      return;
    }
    setState(() => _syncing = true);
    try {
      await services.papers.sync();
      await _load();
      if (mounted) {
        showSnack(
          context,
          services.papers.error ?? 'AI essay grading queue checked',
          error: services.papers.error != null,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _stats == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _stats == null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    final s = _stats!;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SGCard(
            color: SGColors.primary,
            child: Row(children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Welcome to SmartGrade',
                      style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Personalized English Exams • Offline MCQ & AI Essay Grading',
                      style: TextStyle(color: SGColors.secondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: SGColors.secondary,
                  foregroundColor: SGColors.primary,
                ),
                onPressed: () => widget.onNavigate(3),
                icon: const Icon(Icons.document_scanner),
                label: const Text('Scan'),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          const ModeBanner(),
          if (s.pendingMcqReview > 0) ...[
            const SizedBox(height: 10),
            SGCard(
              color: SGColors.tint(SGColors.review, 0.1),
              onTap: () => widget.onNavigate(5),
              child: Row(children: [
                const Icon(Icons.rate_review, color: SGColors.review),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${s.pendingMcqReview} ambiguous/double MCQ mark(s) scored 0 — tap to review',
                  ),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ],
          if (s.pendingAi > 0) ...[
            const SizedBox(height: 10),
            SGCard(
              color: SGColors.tint(SGColors.secondary, 0.1),
              child: Row(children: [
                const Icon(Icons.auto_awesome, color: SGColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('${s.pendingAi} essay answer(s) queued for AI grading'),
                ),
                TextButton(
                  onPressed: _syncing ? null : _syncAi,
                  child: Text(_syncing ? 'Syncing…' : 'Sync now'),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: MediaQuery.of(context).size.width > 600 ? 4 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.35,
            children: [
              StatCard(label: 'Total Students', value: '${s.totalStudents}', icon: Icons.people),
              StatCard(
                label: 'Published Exams',
                value: '${s.totalExams}',
                icon: Icons.assignment,
                color: SGColors.secondary,
              ),
              StatCard(
                label: 'Completed Papers',
                value: '${s.completedPapers}',
                icon: Icons.task_alt,
                color: SGColors.correct,
              ),
              StatCard(
                label: 'Average Score',
                value: s.completedPapers == 0 ? '—' : '${s.averageScore.toStringAsFixed(1)}%',
                icon: Icons.trending_up,
                color: s.completedPapers == 0
                    ? SGColors.unanswered
                    : SGColors.forPercentage(s.averageScore),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(children: [
            Text(
              'Recent exam activity',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            TextButton(onPressed: () => widget.onNavigate(4), child: const Text('All history')),
          ]),
          if (_recent.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No exams yet. Add students on the Students tab, then create an exam to generate per-student QR PDFs.',
                style: TextStyle(color: Colors.black54),
              ),
            ),
          for (final r in _recent)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SGCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StudentPaperResultScreen(
                        paperId: r.paperId,
                        studentId: r.studentId,
                      ),
                    ),
                  );
                  await _load();
                },
                child: Row(children: [
                  CircleAvatar(
                    backgroundColor: SGColors.tint(
                      r.status == 'complete'
                          ? SGColors.forPercentage(r.percentage)
                          : SGColors.review,
                      0.15,
                    ),
                    child: Text(
                      r.status == 'complete' ? '${r.percentage.round()}' : '${r.scannedPages}/${r.totalPages}',
                      style: TextStyle(
                        fontSize: 12,
                        color: r.status == 'complete'
                            ? SGColors.forPercentage(r.percentage)
                            : SGColors.review,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${r.studentName} (${r.studentCode})',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                          '${r.paperTitle} • ${r.subject}',
                          style: const TextStyle(color: Colors.black54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${r.totalScore}/${r.maxScore}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
