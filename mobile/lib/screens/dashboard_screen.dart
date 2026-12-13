import 'package:flutter/material.dart';

import '../models/models.dart';
import '../papers/screen.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';
import 'result_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.onNavigate});
  final void Function(int) onNavigate;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashboardStats? _stats;
  List<SubmissionResult> _recent = [];
  String? _error;
  bool _loading = true;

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
      final r = await services.repo.results();
      if (!mounted) return;
      setState(() {
        _stats = s;
        _recent = r.take(5).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _stats == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _stats == null) return ErrorView(message: _error!, onRetry: _load);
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
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Welcome to SmartGrade',
                      style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                  SizedBox(height: 4),
                  Text('Smart Examination. Accurate Results.', style: TextStyle(color: SGColors.secondary)),
                ]),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: SGColors.secondary, foregroundColor: SGColors.primary),
                onPressed: () => widget.onNavigate(3),
                icon: const Icon(Icons.document_scanner),
                label: const Text('Sheet'),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Card(child: ListTile(
            leading: const Icon(Icons.assignment_outlined),
            title: const Text('Integrated exams'),
            subtitle: const Text('Create, print, scan and grade STEM papers'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PapersScreen())),
          )),
          const ModeBanner(),
          if (s.pendingReview > 0) ...[
            const SizedBox(height: 12),
            SGCard(
              color: SGColors.tint(SGColors.review, 0.1),
              onTap: () => widget.onNavigate(5),
              child: Row(children: [
                const Icon(Icons.rate_review, color: SGColors.review),
                const SizedBox(width: 10),
                Expanded(child: Text('${s.pendingReview} sheet(s) need manual review')),
                const Icon(Icons.chevron_right),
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
                  label: 'Total Exams', value: '${s.totalExams}', icon: Icons.assignment, color: SGColors.secondary),
              StatCard(
                  label: 'Total Submissions',
                  value: '${s.totalSubmissions}',
                  icon: Icons.task_alt,
                  color: SGColors.correct),
              StatCard(
                  label: 'Average Score',
                  value: '${s.averageScore.toStringAsFixed(1)}%',
                  icon: Icons.trending_up,
                  color: SGColors.forPercentage(s.averageScore)),
            ],
          ),
          const SizedBox(height: 20),
          Row(children: [
            Text('Recent results',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            TextButton(onPressed: () => widget.onNavigate(4), child: const Text('Scan history')),
          ]),
          if (_recent.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No submissions yet. Scan a sheet to get started.', style: TextStyle(color: Colors.black54)),
            ),
          for (final r in _recent)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SGCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                onTap: () =>
                    Navigator.push(context, MaterialPageRoute(builder: (_) => ResultDetailScreen(resultId: r.id))),
                child: Row(children: [
                  CircleAvatar(
                    backgroundColor: SGColors.tint(SGColors.forPercentage(r.percentage), 0.15),
                    child: Text('${r.percentage.round()}',
                        style: TextStyle(color: SGColors.forPercentage(r.percentage), fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.studentName, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(r.examTitle, style: const TextStyle(color: Colors.black54, fontSize: 12)),
                    ]),
                  ),
                  Text(r.score, style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
