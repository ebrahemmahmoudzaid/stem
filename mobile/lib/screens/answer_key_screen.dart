import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AnswerKeyScreen extends StatefulWidget {
  const AnswerKeyScreen({super.key, required this.exam});
  final Exam exam;

  @override
  State<AnswerKeyScreen> createState() => _AnswerKeyScreenState();
}

class _AnswerKeyScreenState extends State<AnswerKeyScreen> {
  final Map<int, String> _answers = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final k = await services.repo.answerKey(widget.exam.id);
      if (mounted) {
        setState(() => _answers
          ..clear()
          ..addAll(k));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _filled => List.generate(widget.exam.totalQuestions, (i) => i + 1).where(_answers.containsKey).length;

  Future<void> _save() async {
    final missing = [
      for (var q = 1; q <= widget.exam.totalQuestions; q++)
        if (!_answers.containsKey(q)) q
    ];
    if (missing.isNotEmpty) {
      showSnack(context, 'Missing answers for: ${missing.take(10).join(', ')}${missing.length > 10 ? '...' : ''}',
          error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await services.repo.saveAnswerKey(widget.exam.id, _answers);
      if (!mounted) return;
      showSnack(context, 'Answer key saved', color: SGColors.correct);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exam = widget.exam;
    return Scaffold(
      appBar: AppBar(title: Text('Answer key - ${exam.title}')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(
                value: _filled / exam.totalQuestions, minHeight: 6, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _saving || _loading ? null : _save,
              icon: const Icon(Icons.save),
              label: Text('Save answer key ($_filled/${exam.totalQuestions})'),
            ),
          ]),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorView(message: _error!)
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: exam.totalQuestions,
                  itemBuilder: (_, i) {
                    final q = i + 1;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SGCard(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Row(children: [
                          SizedBox(
                            width: 64,
                            child: Text('Q$q',
                                style: const TextStyle(fontWeight: FontWeight.w700, color: SGColors.primary)),
                          ),
                          Expanded(
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              children: [
                                for (final c in exam.choices)
                                  ChoiceChip(
                                    label: Text(c, style: const TextStyle(fontWeight: FontWeight.w700)),
                                    selected: _answers[q] == c,
                                    selectedColor: SGColors.secondary,
                                    onSelected: (_) => setState(() => _answers[q] = c),
                                  ),
                              ],
                            ),
                          ),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}
