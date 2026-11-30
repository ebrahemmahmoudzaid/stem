import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'result_detail_screen.dart';

class ResultsScreen extends StatefulWidget {
  const ResultsScreen({super.key});

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  List<SubmissionResult> _results = [];
  List<Exam> _exams = [];
  int? _examFilter;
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
      final exams = await services.repo.exams();
      final r = await services.repo.results(examId: _examFilter);
      if (mounted) {
        setState(() {
          _exams = exams;
          _results = r;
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
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: DropdownButtonFormField<int>(
          value: _examFilter ?? -1,
          isExpanded: true,
          decoration: sgInput('Filter by exam', icon: Icons.filter_list),
          items: [
            const DropdownMenuItem(value: -1, child: Text('All exams')),
            for (final e in _exams)
              DropdownMenuItem(value: e.id, child: Text(e.title, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) {
            _examFilter = v == -1 ? null : v;
            _load();
          },
        ),
      ),
      Expanded(child: _body()),
    ]);
  }

  Widget _body() {
    if (_loading && _results.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    if (_results.isEmpty) return const EmptyView(icon: Icons.history, message: 'No scans yet.\nGraded sheets are saved on this phone.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: _results.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final r = _results[i];
          final c = SGColors.forPercentage(r.percentage);
          return SGCard(
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultDetailScreen(resultId: r.id)));
              _load();
            },
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.studentName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    Text('ID ${r.studentCode} - ${r.examTitle}',
                        style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  ]),
                ),
                Text('${r.percentage.toStringAsFixed(1)}%',
                    style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 18)),
              ]),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: r.percentage / 100,
                color: c,
                backgroundColor: SGColors.tint(c, 0.15),
                minHeight: 6,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 6),
              Row(children: [
                _mini(Icons.check_circle, r.correct, SGColors.correct),
                _mini(Icons.cancel, r.wrong, SGColors.wrong),
                _mini(Icons.remove_circle_outline, r.unanswered, SGColors.unanswered),
                _mini(Icons.help, r.review, SGColors.review),
                const Spacer(),
                Icon(r.source == 'auto' ? Icons.sensors : (r.source == 'gallery' ? Icons.photo_library_outlined : Icons.photo_camera_outlined),
                    size: 14, color: Colors.black38),
                const SizedBox(width: 4),
                Text(_fmt(r.createdAt), style: const TextStyle(fontSize: 11, color: Colors.black45)),
              ]),
            ]),
          );
        },
      ),
    );
  }

  Widget _mini(IconData i, int n, Color c) => Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Row(
            children: [Icon(i, size: 14, color: c), const SizedBox(width: 2), Text('$n', style: TextStyle(color: c))]),
      );

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
