import 'package:flutter/material.dart';

import '../models/models.dart';
import '../papers/screen.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'student_profile_screen.dart';

/// Unified scan & exam grading history across all students and published exams.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<ExamHistoryItem> _items = [];
  List<Map<String, dynamic>> _papers = [];
  int? _paperFilter;
  String _statusFilter = 'all';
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
      final papers = await services.papers.papers();
      final items = await services.repo.history(
        paperId: _paperFilter,
        statusFilter: _statusFilter,
      );
      if (mounted) {
        setState(() {
          _papers = papers;
          _items = items;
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
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: DropdownButtonFormField<int>(
          value: _paperFilter ?? -1,
          isExpanded: true,
          decoration: sgInput('Filter by exam', icon: Icons.filter_list),
          items: [
            const DropdownMenuItem(value: -1, child: Text('All exams')),
            for (final p in _papers)
              DropdownMenuItem(
                value: p['id'] as int,
                child: Text(p['title'] as String, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            _paperFilter = v == -1 ? null : v;
            _load();
          },
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(children: [
          for (final entry in const [
            ('all', 'All'),
            ('complete', 'Complete'),
            ('missing_pages', 'Missing pages'),
            ('waiting_ai', 'Waiting AI'),
            ('needs_review', 'MCQ Review'),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                label: Text(entry.$2),
                selected: _statusFilter == entry.$1,
                onSelected: (_) {
                  _statusFilter = entry.$1;
                  _load();
                },
              ),
            ),
        ]),
      ),
      Expanded(child: _body()),
    ]);
  }

  Widget _body() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    if (_items.isEmpty) {
      return const EmptyView(
        icon: Icons.history,
        message: 'No exam history matching this filter yet.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: _items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final item = _items[i];
          final complete = item.status == 'complete';
          final color = complete ? SGColors.forPercentage(item.percentage) : SGColors.review;
          return SGCard(
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => StudentPaperResultScreen(
                    paperId: item.paperId,
                    studentId: item.studentId,
                  ),
                ),
              );
              await _load();
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.studentName,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                          'ID: ${item.studentCode} • ${item.paperTitle} (${item.subject})',
                          style: const TextStyle(color: Colors.black54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Student performance',
                    icon: const Icon(Icons.person_outline, color: SGColors.primary),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => StudentProfileScreen(
                          student: Student(
                            id: item.studentId,
                            studentCode: item.studentCode,
                            fullName: item.studentName,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    complete ? '${item.percentage.toStringAsFixed(1)}%' : '${item.scannedPages}/${item.totalPages}p',
                    style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ]),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: complete ? (item.percentage / 100).clamp(0.0, 1.0) : (item.scannedPages / item.totalPages).clamp(0.0, 1.0),
                  color: color,
                  backgroundColor: SGColors.tint(color, 0.15),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: Text(
                      _statusText(item),
                      style: TextStyle(fontSize: 12, color: complete ? Colors.black54 : SGColors.review),
                    ),
                  ),
                  Text(
                    '${item.totalScore} / ${item.maxScore}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ]),
              ],
            ),
          );
        },
      ),
    );
  }

  static String _statusText(ExamHistoryItem item) {
    return switch (item.status) {
      'complete' => 'Complete (${item.scannedPages}/${item.totalPages} pages)',
      'missing_pages' => 'Missing page(s): ${item.missingPages.join(", ")}',
      'waiting_ai' => 'Waiting for AI essay grading (${item.pendingAi})',
      'needs_review' => '${item.pendingMcqReview} MCQ double/ambiguous mark(s) need review',
      _ => item.status,
    };
  }
}
