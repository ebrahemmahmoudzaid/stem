import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import '../services/app_state.dart';
import '../screens/scan_screen.dart';
import 'editor.dart';
import 'layout.dart';
import 'store.dart';

class PapersScreen extends StatefulWidget {
  const PapersScreen({super.key});
  @override
  State<PapersScreen> createState() => _PapersScreenState();
}

class _PapersScreenState extends State<PapersScreen> {
  final store = services.papers;
  List<RowData> list = [];
  bool busy = false;
  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final data = await store.papers();
    if (mounted) setState(() => list = data);
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
      await reload();
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setup() async {
    final config = await Remote.config();
    if (!mounted) return;
    String address = config['url'] ?? '', token = '';
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Remote AI'),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text(
                      'Written answer images, question text and rubrics go to this service. Bubble grading stays on this device. Use your school’s approved service.'),
                  const SizedBox(height: 16),
                  TextFormField(
                      initialValue: address,
                      onChanged: (s) => address = s.trim(),
                      decoration: const InputDecoration(
                          labelText: 'HTTPS service URL')),
                  const SizedBox(height: 12),
                  TextField(
                      obscureText: true,
                      onChanged: (s) => token = s.trim(),
                      decoration: const InputDecoration(
                          labelText: 'Teacher access token')),
                ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Connect'))
                ]));
    if (ok == true) {
      await Remote.save(address, token);
      await sync();
    }
  }

  Future<void> sync() async {
    await store.sync();
    if (mounted) {
      notice(context,
          store.error ?? (store.running ? 'Already syncing' : 'Queue checked'));
    }
  }

  Future<void> scan(ImageSource source) async {
    final file = await ImagePicker().pickImage(
        source: source, maxWidth: 3200, maxHeight: 3200, imageQuality: 96);
    if (file == null) return;
    final c = await store.scan(file.path);
    if (mounted) {
      notice(context,
          '${c["full_name"]} • ${c["title"]} • Page ${c["page"] + 1} saved');
    }
    unawaited(store.sync());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Integrated exams'), actions: [
        IconButton(
            tooltip: 'Sync written grades',
            onPressed: busy ? null : () => run(sync),
            icon: const Icon(Icons.sync)),
        IconButton(
            tooltip: 'Remote AI',
            onPressed: busy ? null : () => run(setup),
            icon: const Icon(Icons.cloud_outlined))
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (busy) const LinearProgressIndicator(),
        FilledButton.icon(
            onPressed: busy
                ? null
                : () => run(() async {
                      await Navigator.push(context,
                          MaterialPageRoute(builder: (_) => Composer(store)));
                    }),
            icon: const Icon(Icons.add),
            label: const Text('Create exam')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: OutlinedButton.icon(
                  onPressed:
                      busy ? null : () => Navigator.push(context, MaterialPageRoute(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: const Text('Scan integrated pages')),
                          body: const ScanScreen(integrated: true),
                        ))),
                  icon: const Icon(Icons.document_scanner),
                  label: const Text('Scan page'))),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton.icon(
                  onPressed:
                      busy ? null : () => run(() => scan(ImageSource.gallery)),
                  icon: const Icon(Icons.photo),
                  label: const Text('Import')))
        ]),
        const SizedBox(height: 18),
        Text('Published exams', style: Theme.of(context).textTheme.titleLarge),
        const Text(
            'Open an exam to print personalized papers, check missing pages or review grades.'),
        for (final paper in list)
          Card(
              child: ListTile(
                  title: Text(paper['title']),
                  subtitle: Text(
                      '${paper["subject"]} • ${jsonDecode(paper["layout"]).length} pages per student'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => PaperDetail(store, paper))))),
      ]));
}

class PaperDetail extends StatefulWidget {
  const PaperDetail(this.store, this.paper, {super.key});
  final PaperStore store;
  final RowData paper;
  @override
  State<PaperDetail> createState() => _PaperDetailState();
}

class _PaperDetailState extends State<PaperDetail> {
  late final List questions = jsonDecode(widget.paper['questions']);
  late final List pages = jsonDecode(widget.paper['layout']);
  late final int id = widget.paper['id'];
  List<RowData> copies = [];
  Map<int, List<RowData>> results = {};
  Timer? timer;
  bool printing = false;
  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    final all = await widget.store.copies(id);
    final grades = <int, List<RowData>>{};
    for (final c in all.where((c) => c['page'] == 0)) {
      grades[c['student']] = await widget.store.grades(id, c['student']);
    }
    if (mounted) {
      setState(() {
        copies = all;
        results = grades;
      });
    }
  }

  Future<void> printPaper(bool key, [int? student]) async {
    if (printing) return;
    setState(() => printing = true);
    try {
      final selected = copies
          .where((c) => student == null || c['student'] == student)
          .toList();
      final pdf = await renderPaper(
          widget.paper['title'], questions, pages, selected,
          key: key);
      await Printing.layoutPdf(
          name: key ? 'Teacher key' : 'Exam papers',
          onLayout: (_) => pdf,
          dynamicLayout: false);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  Future<void> review(RowData grade) async {
    final q = questions[grade['q']];
    final result = jsonDecode(grade['result']);
    final crops = await widget.store.crops(id, grade['student'], grade['q']);
    final history = await widget.store.db.query('corrections',
        where: 'paper=? AND student=? AND q=?',
        whereArgs: [id, grade['student'], grade['q']]);
    if (!mounted) return;
    final form = GlobalKey<FormState>();
    double? points;
    final value = await showDialog<double>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text('Question ${grade["q"] + 1}'),
                content: SingleChildScrollView(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                      Text(q['prompt']),
                      for (final crop in crops)
                        InteractiveViewer(
                            maxScale: 6, child: Image.memory(crop['crop'])),
                      Text('Read as: ${result["transcript"]}'),
                      Text('Reference: ${q["answer"]}'),
                      for (final (i, r) in (q['rubric'] as List).indexed)
                        Text(
                            '${(result["points"] is List && i < (result["points"] as List).length) ? result["points"][i] : "-"} / ${r["points"]}  ${r["label"]}'),
                      Text(result['explanation']),
                      Text(
                          'Original score: ${result["score"]} / ${q["marks"]}'),
                      for (final h in history)
                        Text('Corrected to ${h["points"]} • ${h["changed"]}'),
                      const SizedBox(height: 12),
                      Form(
                          key: form,
                          child: TextFormField(
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                  labelText: 'Corrected marks'),
                              validator: (s) {
                                points = double.tryParse(s ?? '');
                                return points == null ||
                                        !points!.isFinite ||
                                        points! < 0 ||
                                        points! > q['marks']
                                    ? 'Enter 0 to ${q["marks"]}'
                                    : null;
                              }))
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close')),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate()) {
                          Navigator.pop(ctx, points);
                        }
                      },
                      child: const Text('Correct'))
                ]));
    if (value != null) {
      await widget.store.correct(id, grade['student'], grade['q'], value);
      await load();
    }
  }

  Widget student(RowData c) {
    final id = c['student'];
    final grades = results[id]!;
    final missing = copies
        .where((p) => p['student'] == id && p['scanned'] == 0)
        .map((p) => p['page'] + 1)
        .toList();
    final total = questions.fold<num>(0, (n, q) => n + q['marks']);
    final score = grades.fold<num>(
        0, (n, g) => n + (g['correction'] ?? jsonDecode(g['result'])['score']));
    final complete = grades.length == questions.length && missing.isEmpty;
    final flagged = grades
        .where((g) =>
            jsonDecode(g['result'])['estimated'] == true &&
            g['correction'] == null)
        .length;
    return Card(
        child: ExpansionTile(
            title: Text(c['full_name']),
            subtitle: Text([
              if (complete)
                '$score / $total  (${(100 * score / total).toStringAsFixed(1)}%)'
              else
                'Pending • $score marks so far',
              if (missing.isNotEmpty)
                'Missing pages ${missing.join(", ")}'
              else if (!complete)
                'Waiting for remote grading',
              if (flagged > 0) '$flagged flagged',
            ].join('\n')),
            children: [
          TextButton.icon(
              onPressed: printing ? null : () => printPaper(false, id),
              icon: const Icon(Icons.print),
              label: const Text('Print this copy')),
          for (final g in grades)
            ListTile(
                onTap: () => review(g),
                title: Text('Q${g["q"] + 1}  ${questions[g["q"]]["kind"]}'),
                subtitle: Text(g['correction'] != null
                    ? 'Corrected'
                    : jsonDecode(g['result'])['estimated'] == true
                        ? 'Flagged • check reading'
                        : 'View answer'),
                trailing: Text(
                    '${g["correction"] ?? jsonDecode(g["result"])["score"]} / ${questions[g["q"]]["marks"]}'))
        ]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: Text(widget.paper['title'])),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (printing) const LinearProgressIndicator(),
        FilledButton.icon(
            onPressed:
                printing || copies.isEmpty ? null : () => printPaper(false),
            icon: const Icon(Icons.print),
            label: const Text('Print class papers')),
        TextButton(
            onPressed: printing ? null : () => printPaper(true),
            child: const Text('Print teacher key')),
        if (widget.store.error != null)
          Text('Waiting to retry. ${widget.store.error}'),
        for (final c in copies.where((c) => c['page'] == 0)) student(c)
      ]));
}
