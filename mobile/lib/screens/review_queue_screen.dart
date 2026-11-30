import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'result_detail_screen.dart';

/// Manual Review: every graded sheet that still has uncertain / multiple /
/// partial marks. Opening one shows only the questions that need a decision.
class ReviewQueueScreen extends StatefulWidget {
  const ReviewQueueScreen({super.key});

  @override
  State<ReviewQueueScreen> createState() => _ReviewQueueScreenState();
}

class _ReviewQueueScreenState extends State<ReviewQueueScreen> {
  List<SubmissionResult> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await services.repo.results(needsReviewOnly: true);
      if (mounted) {
        setState(() {
          _items = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    if (_items.isEmpty) {
      return const EmptyView(icon: Icons.task_alt, message: 'Nothing to review.\nAll scanned answers are confident.');
    }
    final pendingQ = _items.fold<int>(0, (a, r) => a + r.review);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        SGCard(
          color: SGColors.tint(SGColors.review, 0.1),
          child: Row(children: [
            const Icon(Icons.rate_review, color: SGColors.review),
            const SizedBox(width: 10),
            Expanded(
              child: Text('$pendingQ question(s) on ${_items.length} sheet(s) need a teacher decision. '
                  'They are not counted as correct until reviewed.'),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        for (final r in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SGCard(
              onTap: () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => ResultDetailScreen(resultId: r.id, initialFilter: 'needs_review')));
                _load();
              },
              child: Row(children: [
                CircleAvatar(
                  backgroundColor: SGColors.tint(SGColors.review, 0.2),
                  child: Text('${r.review}', style: const TextStyle(color: SGColors.review, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.studentName, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${r.examTitle} - current score ${r.score}',
                        style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ]),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
      ]),
    );
  }
}
