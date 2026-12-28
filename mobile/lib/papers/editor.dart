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
  final prompt = TextEditingController();
  final marks = TextEditingController(text: '1');
  final answer = TextEditingController();
  final options = TextEditingController();
  final rubric = TextEditingController();
  String kind = kinds.first;
  int extra = 0;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      fill(widget.initial!);
    }
  }

  void fill(RowData q) {
    kind = q['kind'] as String;
    prompt.text = q['prompt'] as String;
    marks.text = q['marks'].toString();
    answer.text = q['answer'] as String;
    options.text = (q['options'] as List).join('\n');
    rubric.text = (q['rubric'] as List)
        .map((r) => '${r["points"]} ${r["label"]}')
        .join('\n');
    extra = (q['extra'] as int?) ?? 0;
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
        'marks': int.tryParse(marks.text.trim()) ?? 0,
        'answer': choice ? answer.text.trim().toUpperCase() : answer.text.trim(),
        'options': choice ? rows(options.text) : <String>[],
        'rubric': choice
            ? <RowData>[]
            : rows(rubric.text).map((r) {
                final parts = r.split(RegExp(r'\s+'));
                return {
                  'points': int.tryParse(parts.first) ?? 0,
                  'label': parts.skip(1).join(' '),
                };
              }).toList(),
        'extra': kinds.indexOf(kind) >= 3 ? extra : 0,
      };
      validate(q);
      paginate([q]);
      Navigator.pop(context, q);
    } catch (e) {
      notice(context, e);
    }
  }

  Future<void> draft(bool keep) async {
    final trimmedPrompt = prompt.text.trim();
    if (trimmedPrompt.isEmpty) {
      notice(context, 'Enter an English topic or question first.');
      return;
    }
    setState(() => loading = true);
    try {
      final task = keep
          ? 'Keep the question exactly. Draft a model answer and rubric.'
          : 'Create an English question from this topic.';
      final q = await Remote.call('draft', {
        'subject': widget.subject,
        'instructions':
            '$task Type: $kind. Marks: ${marks.text.trim()}. Topic or prompt: $trimmedPrompt. Reference: ${answer.text.trim()}',
      });
      if (keep) {
        q['prompt'] = trimmedPrompt;
      }
      validate(q);
      if (q['kind'] != kind || q['marks'] != int.tryParse(marks.text.trim())) {
        throw const FormatException(
            'AI returned a different type or mark total. Try again.');
      }
      if (mounted) {
        setState(() => fill(q));
      }
    } catch (e) {
      if (mounted) {
        notice(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Question editor')),
        body: AbsorbPointer(
          absorbing: loading,
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              if (loading) const LinearProgressIndicator(),
              DropdownButtonFormField<String>(
                initialValue: kind,
                items: [
                  for (final k in kinds) DropdownMenuItem(value: k, child: Text(k)),
                ],
                onChanged: (v) => setState(() => kind = v!),
              ),
              const SizedBox(height: 6),
              Text(
                kind == 'Choice'
                    ? 'MCQ: graded offline on this phone. Double/ambiguous marks score 0 and require review.'
                    : 'Written/Essay: graded strictly by the configured AI API response (no teacher overrides stored).',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: marks,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Marks'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: prompt,
                minLines: 2,
                maxLines: 8,
                maxLength: 480,
                decoration: const InputDecoration(
                  labelText: 'English question or topic for AI',
                ),
              ),
              Wrap(spacing: 8, children: [
                TextButton.icon(
                  icon: const Icon(Icons.auto_awesome),
                  onPressed: () => draft(false),
                  label: const Text('Draft question'),
                ),
                if (kind != 'Choice')
                  TextButton(
                    onPressed: () => draft(true),
                    child: const Text('Draft answer & rubric'),
                  ),
              ]),
              if (kind == 'Choice')
                TextField(
                  controller: options,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Options A–D, one per line',
                  ),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: answer,
                maxLines: kind == 'Choice' ? 1 : 5,
                maxLength: kind == 'Choice' ? 1 : 500,
                decoration: InputDecoration(
                  labelText: kind == 'Choice' ? 'Correct letter (A–D)' : 'Model answer',
                ),
              ),
              if (kind != 'Choice')
                TextField(
                  controller: rubric,
                  minLines: 3,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: 'Rubric • points then criterion',
                    hintText: '2 Correct formula\n1 Correct units',
                  ),
                ),
              if (kinds.indexOf(kind) >= 3)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: DropdownButtonFormField<int>(
                    initialValue: extra,
                    items: [
                      for (int i = 0; i < 4; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text('$i extra continuation pages'),
                        ),
                    ],
                    onChanged: (v) => setState(() => extra = v!),
                  ),
                ),
              const SizedBox(height: 20),
              FilledButton(onPressed: save, child: const Text('Use question')),
            ],
          ),
        ),
      );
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
    widget.store.db.query('students', orderBy: 'full_name COLLATE NOCASE').then((r) {
      if (mounted) {
        setState(() {
          roster = r;
          selected.addAll(r.map((s) => s['id'] as int));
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
        builder: (_) => QuestionEditor(subject, i == null ? null : questions[i]),
      ),
    );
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
    final list = await widget.store.db.query(
      'bank',
      where: 'subject = ?',
      whereArgs: [subject],
      orderBy: 'id DESC',
    );
    if (!mounted) {
      return;
    }
    if (list.isEmpty) {
      notice(context, 'Save a question to the $subject bank first.');
      return;
    }
    final q = await showModalBottomSheet<RowData>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(children: [
          for (final r in list)
            ListTile(
              title: Text(jsonDecode(r['question'] as String)['prompt'] as String),
              onTap: () => Navigator.pop(
                ctx,
                Map<String, dynamic>.from(jsonDecode(r['question'] as String) as Map),
              ),
            ),
        ]),
      ),
    );
    if (mounted && q != null) {
      setState(() => questions.add(q));
    }
  }

  Future<void> publish() async {
    setState(() => saving = true);
    try {
      await widget.store.publish(
        title.text.trim(),
        subject,
        questions,
        selected.toList(),
      );
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        notice(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalMarks = questions.fold<int>(0, (n, q) => n + (q['marks'] as int));
    final pageCount = questions.isEmpty ? 0 : paginate(questions).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Create English exam')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: title,
            maxLength: 42,
            decoration: const InputDecoration(labelText: 'Exam title'),
          ),
          DropdownButtonFormField<String>(
            initialValue: subject,
            items: [
              for (final s in subjects) DropdownMenuItem(value: s, child: Text(s)),
            ],
            onChanged: questions.isEmpty ? (v) => setState(() => subject = v!) : null,
          ),
          const SizedBox(height: 18),
          Text(
            '${questions.length} questions  •  $totalMarks marks  •  $pageCount page(s)/student',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final (i, q) in questions.indexed)
            Card(
              child: ListTile(
                title: Text('${i + 1}. ${q["prompt"]}'),
                subtitle: Text(
                  '${q["kind"]}  •  ${q["marks"]} marks'
                  '${((q["extra"] as int?) ?? 0) > 0 ? '  •  +${q["extra"]} continuation page(s)' : ''}',
                ),
                onTap: () => edit(i),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'Save to bank') {
                      await widget.store.db.insert('bank', {
                        'subject': subject,
                        'question': jsonEncode(q),
                      });
                      if (context.mounted) {
                        notice(context, 'Saved to $subject bank');
                      }
                    } else {
                      setState(() => questions.removeAt(i));
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'Save to bank', child: Text('Save to bank')),
                    PopupMenuItem(value: 'Remove', child: Text('Remove')),
                  ],
                ),
              ),
            ),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add question'),
            ),
            TextButton(onPressed: bank, child: const Text('Question bank')),
          ]),
          const Divider(height: 32),
          CheckboxListTile(
            title: Text('Students (${selected.length}/${roster.length})'),
            subtitle: const Text('Each selected student receives a personalized QR PDF'),
            value: roster.isNotEmpty && selected.length == roster.length,
            onChanged: (v) => setState(() {
              selected.clear();
              if (v == true) {
                selected.addAll(roster.map((s) => s['id'] as int));
              }
            }),
          ),
          if (roster.isEmpty)
            const Text('Add students on the Students tab before creating an exam.'),
          for (final s in roster)
            CheckboxListTile(
              value: selected.contains(s['id']),
              title: Text(s['full_name'] as String),
              subtitle: Text('ID: ${s['student_code']}'),
              onChanged: (v) => setState(() {
                if (v == true) {
                  selected.add(s['id'] as int);
                } else {
                  selected.remove(s['id']);
                }
              }),
            ),
          const SizedBox(height: 8),
          const Text(
            'Publishing generates unique QR pages (with each student’s name and ID) ready for individual, class, or batch PDF export.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: saving ? null : publish,
            child: const Text('Publish personalized exam'),
          ),
        ],
      ),
    );
  }
}
