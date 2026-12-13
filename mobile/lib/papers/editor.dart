import 'dart:convert';
import 'package:flutter/material.dart';
import 'layout.dart';
import 'store.dart';

void notice(BuildContext context, Object message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message.toString())));
}

class QuestionEditor extends StatefulWidget {
  const QuestionEditor(this.subject, this.initial, {super.key});
  final String subject;
  final RowData? initial;
  @override
  State<QuestionEditor> createState() => _QuestionEditorState();
}

class _QuestionEditorState extends State<QuestionEditor> {
  final prompt = TextEditingController(),
      marks = TextEditingController(text: '1'),
      answer = TextEditingController(),
      options = TextEditingController(),
      rubric = TextEditingController();
  String kind = kinds.first;
  int extra = 0;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    if (widget.initial != null) fill(widget.initial!);
  }

  void fill(RowData q) {
    kind = q['kind'];
    prompt.text = q['prompt'];
    marks.text = q['marks'].toString();
    answer.text = q['answer'];
    options.text = (q['options'] as List).join('\n');
    rubric.text = (q['rubric'] as List)
        .map((r) => '${r["points"]} ${r["label"]}')
        .join('\n');
    extra = q['extra'] ?? 0;
  }

  @override
  void dispose() {
    for (final c in [prompt, marks, answer, options, rubric]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> rows(String s) =>
      s.split('\n').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
  void save() {
    try {
      final choice = kind == 'Choice';
      final q = <String, dynamic>{
        'kind': kind,
        'prompt': prompt.text.trim(),
        'marks': int.tryParse(marks.text) ?? 0,
        'answer':
            choice ? answer.text.trim().toUpperCase() : answer.text.trim(),
        'options': choice ? rows(options.text) : [],
        'rubric': choice
            ? []
            : rows(rubric.text).map((r) {
                final parts = r.split(RegExp(r'\s+'));
                return {
                  'points': int.tryParse(parts.first) ?? 0,
                  'label': parts.skip(1).join(' ')
                };
              }).toList(),
        'extra': kinds.indexOf(kind) >= 3 ? extra : 0
      };
      validate(q);
      paginate([q]);
      Navigator.pop(context, q);
    } catch (e) {
      notice(context, e);
    }
  }

  Future<void> draft(bool keep) async {
    if (prompt.text.trim().isEmpty) {
      notice(context, 'Enter a topic or question first.');
      return;
    }
    setState(() => loading = true);
    try {
      final task = keep
          ? 'Keep the question exactly. Draft a model answer and rubric.'
          : 'Create a question from this topic.';
      final q = await Remote.call('draft', {
        'subject': widget.subject,
        'instructions':
            '$task Type: $kind. Marks: ${marks.text}. Topic or prompt: ${prompt.text}. Reference: ${answer.text}'
      });
      if (keep) q['prompt'] = prompt.text;
      validate(q);
      if (q['kind'] != kind || q['marks'] != int.tryParse(marks.text)) {
        throw const FormatException(
            'AI returned a different type or mark total. Try again.');
      }
      if (mounted) fill(q);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Question editor')),
      body: AbsorbPointer(
          absorbing: loading,
          child: ListView(padding: const EdgeInsets.all(18), children: [
            if (loading) const LinearProgressIndicator(),
            DropdownButtonFormField<String>(
                initialValue: kind,
                items: [
                  for (final k in kinds)
                    DropdownMenuItem(value: k, child: Text(k))
                ],
                onChanged: (v) => setState(() => kind = v!)),
            const SizedBox(height: 14),
            TextField(
                controller: marks,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Marks')),
            const SizedBox(height: 14),
            TextField(
                controller: prompt,
                minLines: 2,
                maxLines: 8,
                maxLength: 480,
                decoration: const InputDecoration(
                    labelText: 'Question or topic for AI')),
            Wrap(spacing: 8, children: [
              TextButton.icon(
                  icon: const Icon(Icons.auto_awesome),
                  onPressed: () => draft(false),
                  label: const Text('Draft question')),
              if (kind != 'Choice')
                TextButton(
                    onPressed: () => draft(true),
                    child: const Text('Draft answer & rubric'))
            ]),
            if (kind == 'Choice')
              TextField(
                  controller: options,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                      labelText: 'Options A–D, one per line')),
            const SizedBox(height: 14),
            TextField(
                controller: answer,
                maxLines: kind == 'Choice' ? 1 : 5,
                maxLength: kind == 'Choice' ? 1 : 500,
                decoration: InputDecoration(
                    labelText:
                        kind == 'Choice' ? 'Correct letter' : 'Model answer')),
            if (kind != 'Choice')
              TextField(
                  controller: rubric,
                  minLines: 3,
                  maxLines: 10,
                  decoration: const InputDecoration(
                      labelText: 'Rubric • points then criterion',
                      hintText: '2 Correct formula\n1 Correct units')),
            if (kinds.indexOf(kind) >= 3)
              DropdownButtonFormField<int>(
                  initialValue: extra,
                  items: [
                    for (int i = 0; i < 4; i++)
                      DropdownMenuItem(
                          value: i, child: Text('$i extra writing pages'))
                  ],
                  onChanged: (v) => setState(() => extra = v!)),
            const SizedBox(height: 20),
            FilledButton(onPressed: save, child: const Text('Use question'))
          ])));
}

class Composer extends StatefulWidget {
  const Composer(this.store, {super.key});
  final PaperStore store;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final title = TextEditingController();
  final questions = <RowData>[];
  final selected = <int>{};
  List<RowData> roster = [];
  String subject = subjects.first;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    widget.store.db.query('students', orderBy: 'full_name').then((r) {
      if (mounted) {
        setState(() {
          roster = r;
        });
      }
    });
  }

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> edit([int? i]) async {
    final q = await Navigator.push<RowData>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                QuestionEditor(subject, i == null ? null : questions[i])));
    if (mounted && q != null) {
      setState(() {
        if (i == null) {
          questions.add(q);
        } else {
          questions[i] = q;
        }
      });
    }
  }

  Future<void> bank() async {
    final list = await widget.store.db.query('bank',
        where: 'subject=?', whereArgs: [subject], orderBy: 'id DESC');
    if (!mounted) return;
    if (list.isEmpty) {
      notice(context, 'Bookmark a question to save it in this subject.');
      return;
    }
    final q = await showModalBottomSheet<RowData>(
        context: context,
        builder: (ctx) => SafeArea(
                child: ListView(children: [
              for (final r in list)
                ListTile(
                    title: Text(jsonDecode(r['question'] as String)['prompt']),
                    onTap: () =>
                        Navigator.pop(ctx, jsonDecode(r['question'] as String)))
            ])));
    if (mounted && q != null) setState(() => questions.add(q));
  }

  Future<void> publish() async {
    setState(() => saving = true);
    try {
      await widget.store
          .publish(title.text.trim(), subject, questions, selected.toList());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          notice(context, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Create exam')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
            controller: title,
            maxLength: 42,
            decoration: const InputDecoration(labelText: 'Exam title')),
        DropdownButtonFormField<String>(
            initialValue: subject,
            items: [
              for (final s in subjects)
                DropdownMenuItem(value: s, child: Text(s))
            ],
            onChanged:
                questions.isEmpty ? (v) => setState(() => subject = v!) : null),
        const SizedBox(height: 18),
        Text(
            '${questions.length} questions  •  ${questions.fold<int>(0, (n, q) => n + (q["marks"] as int))} marks',
            style: Theme.of(context).textTheme.titleMedium),
        for (final (i, q) in questions.indexed)
          Card(
              child: ListTile(
                  title: Text('${i + 1}. ${q["prompt"]}'),
                  subtitle: Text('${q["kind"]}  •  ${q["marks"]} marks'),
                  onTap: () => edit(i),
                  trailing: PopupMenuButton<String>(
                      onSelected: (v) async {
                        if (v == 'Save to bank') {
                          await widget.store.db.insert('bank',
                              {'subject': subject, 'question': jsonEncode(q)});
                          if (context.mounted) {
                            notice(context, 'Saved to $subject bank');
                          }
                        } else {
                          setState(() => questions.removeAt(i));
                        }
                      },
                      itemBuilder: (_) => [
                            for (final v in ['Save to bank', 'Remove'])
                              PopupMenuItem(value: v, child: Text(v))
                          ]))),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Question')),
          TextButton(onPressed: bank, child: const Text('Question bank'))
        ]),
        const Divider(height: 32),
        CheckboxListTile(
            title: Text('Students (${selected.length}/${roster.length})'),
            value: roster.isNotEmpty && selected.length == roster.length,
            onChanged: (v) => setState(() {
                  selected.clear();
                  if (v!) selected.addAll(roster.map((s) => s['id'] as int));
                })),
        if (roster.isEmpty)
          const Text(
              'Add students on the Students tab before creating a paper.'),
        for (final s in roster)
          CheckboxListTile(
              value: selected.contains(s['id']),
              title: Text(s['full_name']),
              subtitle: Text(s['student_code']),
              onChanged: (v) => setState(() {
                    if (v!) {
                      selected.add(s['id']);
                    } else {
                      selected.remove(s['id']);
                    }
                  })),
        const Text(
            'Publishing freezes this version, including its answer key and rubrics. Tap any question to edit before publishing.'),
        const SizedBox(height: 14),
        FilledButton(
            onPressed: saving ? null : publish,
            child: const Text('Publish personalized papers'))
      ]));
}
