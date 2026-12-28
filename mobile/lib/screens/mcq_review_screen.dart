import 'package:flutter/material.dart';

import '../models/models.dart';
import '../papers/screen.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// MCQ-only review queue for double or ambiguous offline bubble marks (scored 0).
/// Essay questions are graded strictly by the AI API and never appear here.
class McqReviewScreen extends StatefulWidget {
  const McqReviewScreen({super.key});

  @override
  State<McqReviewScreen> createState() => _McqReviewScreenState();
}

class _McqReviewScreenState extends State<McqReviewScreen> {
  List<PendingMcqReview> _items = [];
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
      final list = await services.repo.pendingMcqReviews();
      if (mounted) {
        setState(() {
          _items = list;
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

  Future<void> _resolve(PendingMcqReview item) async {
    final crops = await services.papers.crops(
      item.paperId,
      item.studentId,
      item.questionIndex,
    );
    if (!mounted) {
      return;
    }
    final changed = await showMcqResolveSheet(
      context,
      paperId: item.paperId,
      studentId: item.studentId,
      questionIndex: item.questionIndex,
      prompt: item.prompt,
      options: item.options,
      correctAnswer: item.correctAnswer,
      crops: crops,
    );
    if (changed) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    if (_items.isEmpty) {
      return const EmptyView(
        icon: Icons.task_alt,
        message: 'No ambiguous MCQ marks to review.\nAll scanned MCQ bubbles are clear.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SGCard(
            color: SGColors.tint(SGColors.review, 0.1),
            child: Row(children: [
              const Icon(Icons.rate_review, color: SGColors.review),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${_items.length} MCQ question(s) had double or ambiguous marks and are currently scored 0. '
                  'Tap a question to record the student’s actual bubble mark.',
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          for (final item in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SGCard(
                onTap: () => _resolve(item),
                child: Row(children: [
                  CircleAvatar(
                    backgroundColor: SGColors.tint(SGColors.review, 0.2),
                    child: Text(
                      'Q${item.questionIndex + 1}',
                      style: const TextStyle(
                        color: SGColors.review,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item.studentName} (${item.studentCode})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${item.paperTitle} • ${item.subject}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        Text(
                          item.prompt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
