import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'answer_key_screen.dart';

class ExamsScreen extends StatefulWidget {
  const ExamsScreen({super.key});

  @override
  State<ExamsScreen> createState() => _ExamsScreenState();
}

class _ExamsScreenState extends State<ExamsScreen> {
  List<Exam> _exams = [];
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
      final e = await services.repo.exams();
      if (mounted) {
        setState(() {
          _exams = e;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Exam? exam]) async {
    final saved = await showModalBottomSheet<Exam>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ExamForm(exam: exam),
    );
    if (saved == null) return;
    await _load();
    if (!mounted) return;
    if (exam == null || !saved.hasAnswerKey) {
      showSnack(context, 'Exam saved. Now enter the answer key.', color: SGColors.correct);
      await Navigator.push(context, MaterialPageRoute(builder: (_) => AnswerKeyScreen(exam: saved)));
      _load();
    }
  }

  Future<void> _delete(Exam e) async {
    if (!await confirmDialog(context, 'Delete exam?', 'Delete "${e.title}", its answer key and all results?')) return;
    try {
      await services.repo.deleteExam(e.id);
      _load();
    } catch (err) {
      if (mounted) showSnack(context, err.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading && _exams.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = ErrorView(message: _error!, onRetry: _load);
    } else if (_exams.isEmpty) {
      body = const EmptyView(icon: Icons.assignment_outlined, message: 'No exams yet.\nTap "New exam" to create one.');
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          itemCount: _exams.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) => _tile(_exams[i]),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('New exam'),
      ),
      body: body,
    );
  }

  Widget _tile(Exam e) {
    return SGCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(e.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          Text('ID ${e.id.toString().padLeft(3, '0')}',
              style: const TextStyle(color: SGColors.primary, fontWeight: FontWeight.w600)),
        ]),
        if (e.subject.isNotEmpty) Text(e.subject, style: const TextStyle(color: Colors.black54)),
        if (e.description.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(e.description, maxLines: 2, overflow: TextOverflow.ellipsis)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          Chip(label: Text('${e.totalQuestions} questions'), visualDensity: VisualDensity.compact),
          Chip(label: Text('Choices ${e.choices.join('')}'), visualDensity: VisualDensity.compact),
          Chip(
            avatar: Icon(e.hasAnswerKey ? Icons.check_circle : Icons.warning_amber,
                color: e.hasAnswerKey ? SGColors.correct : SGColors.review, size: 18),
            label: Text(e.hasAnswerKey ? 'Answer key ready' : 'No answer key'),
            visualDensity: VisualDensity.compact,
          ),
        ]),
        const Divider(),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton.icon(
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => AnswerKeyScreen(exam: e)));
              _load();
            },
            icon: const Icon(Icons.key),
            label: const Text('Answer key'),
          ),
          IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(e)),
          IconButton(icon: const Icon(Icons.delete_outline, color: SGColors.wrong), onPressed: () => _delete(e)),
        ]),
      ]),
    );
  }
}

class ExamForm extends StatefulWidget {
  const ExamForm({super.key, this.exam});
  final Exam? exam;

  @override
  State<ExamForm> createState() => _ExamFormState();
}

class _ExamFormState extends State<ExamForm> {
  final _key = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.exam?.title);
  late final _subject = TextEditingController(text: widget.exam?.subject);
  late final _desc = TextEditingController(text: widget.exam?.description);
  late final _count = TextEditingController(text: '${widget.exam?.totalQuestions ?? 20}');
  late int _choices = widget.exam?.choicesCount ?? 4;
  bool _saving = false;

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final exam = await services.repo.saveExam(id: widget.exam?.id, body: {
        'title': _title.text.trim(),
        'subject': _subject.text.trim(),
        'description': _desc.text.trim(),
        'total_questions': int.parse(_count.text.trim()),
        'choices_count': _choices,
      });
      if (mounted) Navigator.pop(context, exam);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Form(
        key: _key,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.exam == null ? 'Create exam' : 'Edit exam',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            TextFormField(
              controller: _title,
              decoration: sgInput('Exam title', icon: Icons.title),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(controller: _subject, decoration: sgInput('Subject', icon: Icons.book_outlined)),
            const SizedBox(height: 12),
            TextFormField(
              controller: _count,
              keyboardType: TextInputType.number,
              decoration: sgInput('Number of questions',
                  icon: Icons.format_list_numbered, helper: '1 - 100 (same printed sheet)'),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n < 1 || n > 100) return 'Enter 1 to 100';
                return null;
              },
            ),
            const SizedBox(height: 12),
            const Text('Number of choices'),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 2, label: Text('A-B')),
                ButtonSegment(value: 3, label: Text('A-C')),
                ButtonSegment(value: 4, label: Text('A-D')),
              ],
              selected: {_choices},
              onSelectionChanged: (s) => setState(() => _choices = s.first),
            ),
            const SizedBox(height: 12),
            TextFormField(controller: _desc, maxLines: 2, decoration: sgInput('Description', icon: Icons.notes)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save),
              label: const Text('Save exam'),
            ),
          ]),
        ),
      ),
    );
  }
}
