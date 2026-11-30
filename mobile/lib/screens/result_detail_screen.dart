import 'dart:io';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Results summary + detailed per-question answer review.
class ResultDetailScreen extends StatefulWidget {
  const ResultDetailScreen({super.key, required this.resultId, this.initial, this.initialFilter = 'all'});
  final int resultId;
  final SubmissionResult? initial;
  final String initialFilter;

  @override
  State<ResultDetailScreen> createState() => _ResultDetailScreenState();
}

class _ResultDetailScreenState extends State<ResultDetailScreen> {
  SubmissionResult? _r;
  String? _error;
  late String _filter = widget.initialFilter;

  @override
  void initState() {
    super.initState();
    _r = widget.initial;
    if (_r == null || _r!.answers.isEmpty) _load();
  }

  Future<void> _load() async {
    try {
      final r = await services.repo.result(widget.resultId);
      if (mounted) setState(() => _r = r);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _showImage(String path, String title) {
    final f = File(path);
    if (path.isEmpty || !f.existsSync()) {
      showSnack(context, 'Image not available on this device', error: true);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          backgroundColor: Colors.black,
          body: InteractiveViewer(maxScale: 6, child: Center(child: Image.file(f))),
        ),
      ),
    );
  }

  /// Bottom sheet where the teacher records what is really on the paper.
  Future<void> _review(AnswerDetail a) async {
    final r = _r!;
    final choices = const ['A', 'B', 'C', 'D'].sublist(0, r.choicesCount);
    // Returns the chosen letter, '' for blank, or null if dismissed.
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Review question ${a.questionNumber}',
                style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                'Scanner read: ${a.selectedAnswer ?? 'nothing'}  -  Status: ${SGColors.labelForStatus(a.status)}'
                '\nCorrect answer: ${a.correctAnswer ?? '-'}',
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 16),
            const Text('What did the student mark on the paper?', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Row(children: [
              for (final ch in choices)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: ch == a.correctAnswer ? SGColors.tint(SGColors.correct, 0.18) : null,
                      ),
                      onPressed: () => Navigator.pop(c, ch),
                      child: Text(ch, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(c, ''),
              icon: const Icon(Icons.remove_circle_outline),
              label: const Text('Left blank / invalid'),
            ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    try {
      final updated = await services.repo.overrideAnswer(r.id, a.questionNumber, picked.isEmpty ? null : picked);
      if (!mounted) return;
      setState(() => _r = updated);
      showSnack(
          context,
          'Q${a.questionNumber} updated - score now ${updated.score} '
          '(${updated.percentage.toStringAsFixed(1)}%)',
          color: SGColors.correct);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, 'Delete result?', 'This submission will be permanently removed.')) return;
    try {
      await services.repo.deleteResult(widget.resultId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(title: const Text('Result'), actions: [
        if (_r != null)
          PopupMenuButton<String>(
            icon: const Icon(Icons.image_outlined),
            tooltip: 'Sheet images',
            onSelected: (v) => v == 'orig'
                ? _showImage(_r!.imagePath, 'Captured sheet')
                : _showImage(_r!.previewPath ?? '', 'Rectified sheet (OMR view)'),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'orig', child: Text('Captured photo')),
              if (_r!.previewPath != null) const PopupMenuItem(value: 'rect', child: Text('Rectified sheet (OMR view)')),
            ],
          ),
        IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete', onPressed: _delete),
      ]),
      body: r == null
          ? (_error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : _content(r),
    );
  }

  Widget _content(SubmissionResult r) {
    final answers = _filter == 'all' ? r.answers : r.answers.where((a) => a.status == _filter).toList();
    final color = SGColors.forPercentage(r.percentage);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SGCard(
          child: Row(children: [
            SizedBox(
              width: 104,
              height: 104,
              child: Stack(fit: StackFit.expand, children: [
                CircularProgressIndicator(
                  value: r.percentage / 100,
                  strokeWidth: 10,
                  color: color,
                  backgroundColor: SGColors.tint(color, 0.15),
                ),
                Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${r.percentage.toStringAsFixed(r.percentage % 1 == 0 ? 0 : 1)}%',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
                    Text(r.score, style: const TextStyle(color: Colors.black54)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.studentName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                Text('Student ID: ${r.studentCode}', style: const TextStyle(color: Colors.black54)),
                const SizedBox(height: 6),
                Text(r.examTitle, style: const TextStyle(fontWeight: FontWeight.w600, color: SGColors.primary)),
                Text('Total questions: ${r.totalQuestions}', style: const TextStyle(color: Colors.black54)),
                const SizedBox(height: 4),
                Text('Final score: ${r.score}', style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SGCard(
          child: Column(children: [
            _bar('Correct', r.correct, r.totalQuestions, SGColors.correct, Icons.check_circle),
            _bar('Wrong', r.wrong, r.totalQuestions, SGColors.wrong, Icons.cancel),
            _bar('Unanswered', r.unanswered, r.totalQuestions, SGColors.unanswered, Icons.remove_circle_outline),
            _bar('Needs review', r.review, r.totalQuestions, SGColors.review, Icons.help),
          ]),
        ),
        if (r.warnings.isNotEmpty) ...[
          const SizedBox(height: 12),
          SGCard(
            color: SGColors.tint(SGColors.review, 0.1),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.warning_amber, color: SGColors.review),
                SizedBox(width: 6),
                Text('Warnings', style: TextStyle(fontWeight: FontWeight.w700)),
              ]),
              for (final w in r.warnings) Padding(padding: const EdgeInsets.only(top: 4), child: Text('- $w')),
            ]),
          ),
        ],
        if (r.review > 0)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              '${r.review} question(s) had multiple, partial or unclear marks. They are NOT counted as correct. '
              'Check them on the paper and tap a question to record the real answer.',
              style: const TextStyle(color: SGColors.review, fontSize: 12),
            ),
          ),
        const SizedBox(height: 16),
        Text('Detailed answer review',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final f in const ['all', 'correct', 'wrong', 'unanswered', 'needs_review'])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(f == 'all' ? 'All' : SGColors.labelForStatus(f)),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: const Row(children: [
            SizedBox(width: 44, child: Text('Q', style: TextStyle(fontWeight: FontWeight.w700))),
            Expanded(child: Text('Student', style: TextStyle(fontWeight: FontWeight.w700))),
            Expanded(child: Text('Correct', style: TextStyle(fontWeight: FontWeight.w700))),
            SizedBox(width: 120, child: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
          ]),
        ),
        for (final a in answers) _answerRow(a),
        if (answers.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No questions in this category.')),
      ],
    );
  }

  Widget _bar(String label, int n, int total, Color c, IconData icon) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Icon(icon, color: c, size: 20),
          const SizedBox(width: 8),
          SizedBox(width: 100, child: Text(label)),
          Expanded(
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : n / total,
              color: c,
              backgroundColor: SGColors.tint(c, 0.12),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          SizedBox(
              width: 36,
              child: Text('$n', textAlign: TextAlign.end, style: TextStyle(fontWeight: FontWeight.w700, color: c))),
        ]),
      );

  Widget _answerRow(AnswerDetail a) {
    final c = SGColors.forStatus(a.status);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: SGColors.tint(c, 0.08),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _review(a),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c, width: 4)),
            ),
            child: Row(children: [
              SizedBox(
                  width: 44, child: Text('${a.questionNumber}', style: const TextStyle(fontWeight: FontWeight.w700))),
              Expanded(
                child: Text(a.selectedAnswer ?? '-',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: a.status == 'correct'
                            ? SGColors.correct
                            : (a.status == 'wrong' ? SGColors.wrong : Colors.black87))),
              ),
              Expanded(child: Text(a.correctAnswer ?? '-', style: const TextStyle(fontWeight: FontWeight.w700))),
              SizedBox(
                width: 120,
                child: Row(children: [
                  Icon(SGColors.iconForStatus(a.status), color: c, size: 18),
                  const SizedBox(width: 4),
                  Flexible(
                      child: Text(SGColors.labelForStatus(a.status),
                          style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600))),
                  if (a.manuallyReviewed)
                    const Tooltip(
                      message: 'Corrected by teacher',
                      child: Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(Icons.verified_user, size: 14, color: SGColors.primary),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
