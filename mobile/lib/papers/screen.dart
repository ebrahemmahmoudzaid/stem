import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../models/models.dart';
import '../screens/scan_screen.dart';
import '../screens/student_profile_screen.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'editor.dart';
import 'layout.dart';
import 'store.dart';

/// Opens the Remote AI API configuration dialog. Preserves any already-saved token
/// if the teacher updates only the HTTPS URL.
Future<bool> showRemoteAiDialog(BuildContext context) async {
  final config = await Remote.config();
  if (!context.mounted) {
    return false;
  }
  final hasSavedToken = ((config['token'] as String?) ?? '').isNotEmpty;
  String address = (config['url'] as String?) ?? '';
  String token = '';
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Remote AI API'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Essay and written answers are graded exclusively by this HTTPS AI service. '
              'MCQ bubble grading stays offline on this phone.',
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: address,
              keyboardType: TextInputType.url,
              onChanged: (s) => address = s.trim(),
              decoration: const InputDecoration(
                labelText: 'HTTPS service URL',
                hintText: 'https://grading.school.edu',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              obscureText: true,
              onChanged: (s) => token = s.trim(),
              decoration: InputDecoration(
                labelText: hasSavedToken
                    ? 'Access token (saved — leave blank to keep)'
                    : 'Access token',
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (hasSavedToken)
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'clear'),
            child: const Text('Disconnect', style: TextStyle(color: SGColors.wrong)),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, 'save'),
          child: const Text('Save & sync'),
        ),
      ],
    ),
  );
  if (action == 'clear') {
    await Remote.clear();
    if (context.mounted) {
      notice(context, 'Remote AI disconnected');
    }
    return true;
  }
  if (action == 'save') {
    await Remote.save(address, token);
    await services.papers.sync();
    if (context.mounted) {
      notice(
        context,
        services.papers.error ?? 'Remote AI connected and queue checked',
      );
    }
    return true;
  }
  return false;
}

/// Shows an MCQ-only bottom sheet to resolve a double or ambiguous offline bubble mark.
/// Essays are graded strictly by AI and never open this sheet.
Future<bool> showMcqResolveSheet(
  BuildContext context, {
  required int paperId,
  required int studentId,
  required int questionIndex,
  required String prompt,
  required List<String> options,
  required String correctAnswer,
  required List<RowData> crops,
}) async {
  final choices = const ['A', 'B', 'C', 'D'].sublist(0, options.length);
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Resolve MCQ Q${questionIndex + 1}',
                style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(prompt),
              const SizedBox(height: 6),
              Text(
                'Double or ambiguous mark was scored 0. Select what the student actually marked (Key: $correctAnswer).',
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (final crop in crops)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.black12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Image.memory(
                      Uint8List.fromList((crop['crop'] as List).cast<int>()),
                    ),
                  ),
                ),
              Row(children: [
                for (final ch in choices)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          backgroundColor:
                              ch == correctAnswer ? SGColors.tint(SGColors.correct, 0.18) : null,
                        ),
                        onPressed: () => Navigator.pop(ctx, ch),
                        child: Text(
                          ch,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, ''),
                icon: const Icon(Icons.remove_circle_outline),
                label: const Text('Left blank / invalid (0 marks)'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (picked == null || !context.mounted) {
    return false;
  }
  try {
    await services.papers.resolveMcqReview(
      paperId,
      studentId,
      questionIndex,
      picked.isEmpty ? null : picked,
    );
    if (context.mounted) {
      showSnack(
        context,
        'Q${questionIndex + 1} updated (${picked.isEmpty ? 'Blank' : picked})',
        color: SGColors.correct,
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      showSnack(context, e.toString(), error: true);
    }
    return false;
  }
}

void openFullPageViewer(BuildContext context, String path, String title) {
  final file = File(path);
  if (path.isEmpty || !file.existsSync()) {
    showSnack(context, 'Full page photo not available on this device', error: true);
    return;
  }
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title)),
        backgroundColor: Colors.black,
        body: InteractiveViewer(
          maxScale: 6,
          child: Center(child: Image.file(file)),
        ),
      ),
    ),
  );
}

class PapersScreen extends StatefulWidget {
  const PapersScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<PapersScreen> createState() => _PapersScreenState();
}

class _PapersScreenState extends State<PapersScreen> {
  final store = services.papers;
  List<RowData> list = [];
  bool busy = false;
  int pendingAi = 0;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final data = await store.papers();
    final pending = await store.pendingAiCount();
    if (mounted) {
      setState(() {
        list = data;
        pendingAi = pending;
      });
    }
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) {
      return;
    }
    setState(() => busy = true);
    try {
      await work();
      await reload();
    } catch (e) {
      if (mounted) {
        notice(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> sync() async {
    if (!await Remote.isConfigured()) {
      if (mounted) {
        await showRemoteAiDialog(context);
      }
      return;
    }
    await store.sync();
    if (mounted) {
      notice(
        context,
        store.error ?? (store.running ? 'Already syncing' : 'AI essay queue checked'),
      );
    }
  }

  Future<void> importPhoto() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 3200,
      maxHeight: 3200,
      imageQuality: 96,
    );
    if (file == null) {
      return;
    }
    final c = await store.scan(file.path);
    if (mounted) {
      final missing = (c['missing_pages'] as List).cast<int>();
      notice(
        context,
        '${c["full_name"]} (${c["student_code"]}) • ${c["title"]} • Page ${(c["page"] as int) + 1}/${c["total_pages"]}'
        '${missing.isEmpty ? ' complete' : ' (${missing.length} page(s) remaining)'}',
      );
    }
    unawaited(store.sync());
  }

  Widget _content() {
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          FilledButton.icon(
            onPressed: busy
                ? null
                : () => run(() async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => Composer(store)),
                      );
                    }),
            icon: const Icon(Icons.add),
            label: const Text('Create exam (MCQ + Essay)'),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy ? null : () => run(importPhoto),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Import page'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy ? null : () => run(sync),
                icon: const Icon(Icons.sync),
                label: Text(pendingAi > 0 ? 'Sync AI ($pendingAi)' : 'Sync AI'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Remote AI settings',
              onPressed: busy ? null : () => run(() => showRemoteAiDialog(context)),
              icon: const Icon(Icons.cloud_outlined),
            ),
          ]),
          const SizedBox(height: 18),
          Text(
            'Published exams',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Open an exam to export per-student PDFs, class PDFs, batch ZIPs, or review results.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            const EmptyView(
              icon: Icons.assignment_outlined,
              message: 'No exams yet.\nTap "Create exam" to generate personalized QR PDFs.',
            ),
          for (final paper in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SGCard(
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => PaperDetail(store, paper)),
                  );
                  await reload();
                },
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: SGColors.tint(SGColors.primary, 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.description_outlined, color: SGColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          paper['title'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${paper["subject"]} • ${(jsonDecode(paper["questions"] as String) as List).length} Qs • ${(jsonDecode(paper["layout"] as String) as List).length} page(s)/student',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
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

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return _content();
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Exams'),
        actions: [
          IconButton(
            tooltip: 'Sync AI essay grades',
            onPressed: busy ? null : () => run(sync),
            icon: const Icon(Icons.sync),
          ),
          IconButton(
            tooltip: 'Remote AI settings',
            onPressed: busy ? null : () => run(() => showRemoteAiDialog(context)),
            icon: const Icon(Icons.cloud_outlined),
          ),
        ],
      ),
      body: _content(),
    );
  }
}

class PaperDetail extends StatefulWidget {
  const PaperDetail(this.store, this.paper, {super.key});
  final PaperStore store;
  final RowData paper;

  @override
  State<PaperDetail> createState() => _PaperDetailState();
}

class _PaperDetailState extends State<PaperDetail> {
  late final List questions = jsonDecode(widget.paper['questions'] as String) as List;
  late final List pages = jsonDecode(widget.paper['layout'] as String) as List;
  late final int id = widget.paper['id'] as int;
  List<RowData> copies = [];
  Map<int, List<RowData>> results = {};
  Timer? timer;
  bool busy = false;
  bool aiConfigured = false;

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
    final configured = await Remote.isConfigured();
    final grades = <int, List<RowData>>{};
    for (final c in all.where((c) => c['page'] == 0)) {
      grades[c['student'] as int] = await widget.store.grades(id, c['student'] as int);
    }
    if (mounted) {
      setState(() {
        copies = all;
        results = grades;
        aiConfigured = configured;
      });
    }
  }

  Future<void> _exportClassPdf({bool share = false, bool key = false}) async {
    if (busy) {
      return;
    }
    setState(() => busy = true);
    try {
      final pdf = await renderPaper(
        widget.paper['title'] as String,
        questions,
        pages,
        copies,
        key: key,
      );
      final name = key
          ? '${sanitizeSlug(widget.paper["title"] as String)}_answer_key.pdf'
          : '${sanitizeSlug(widget.paper["title"] as String)}_class.pdf';
      if (share) {
        await Printing.sharePdf(bytes: pdf, filename: name);
      } else {
        await Printing.layoutPdf(
          name: name,
          onLayout: (_) => pdf,
          dynamicLayout: false,
        );
      }
    } catch (e) {
      if (mounted) {
        notice(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _exportStudentPdf(int studentId, {bool share = false}) async {
    if (busy) {
      return;
    }
    setState(() => busy = true);
    try {
      final selected = copies.where((c) => c['student'] == studentId).toList();
      final rendered = await renderStudentPaper(
        widget.paper['title'] as String,
        questions,
        pages,
        selected,
      );
      if (share) {
        await Printing.sharePdf(bytes: rendered.bytes, filename: rendered.filename);
      } else {
        await Printing.layoutPdf(
          name: rendered.filename,
          onLayout: (_) => rendered.bytes,
          dynamicLayout: false,
        );
      }
    } catch (e) {
      if (mounted) {
        notice(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _exportAllStudentPdfs() async {
    if (busy || copies.isEmpty) {
      return;
    }
    setState(() => busy = true);
    try {
      final root = await getApplicationDocumentsDirectory();
      final exported = await exportAllStudentPdfs(
        paperId: id,
        title: widget.paper['title'] as String,
        questions: questions,
        pages: pages,
        allCopies: copies,
        rootDir: root,
      );
      if (!mounted) {
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Exported ${exported.pdfFiles.length} student PDFs',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  'Saved in: ${exported.directory.path}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final bytes = await exported.zipFile.readAsBytes();
                    await Printing.sharePdf(
                      bytes: bytes,
                      filename: p.basename(exported.zipFile.path),
                    );
                  },
                  icon: const Icon(Icons.folder_zip_outlined),
                  label: Text('Share ZIP bundle (${p.basename(exported.zipFile.path)})'),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: exported.pdfFiles.length,
                    itemBuilder: (_, idx) {
                      final f = exported.pdfFiles[idx];
                      final fname = p.basename(f.path);
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.picture_as_pdf_outlined),
                        title: Text(fname, overflow: TextOverflow.ellipsis),
                        trailing: IconButton(
                          icon: const Icon(Icons.share_outlined),
                          tooltip: 'Share PDF',
                          onPressed: () async {
                            final bytes = await f.readAsBytes();
                            await Printing.sharePdf(bytes: bytes, filename: fname);
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        notice(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _deleteExam() async {
    final ok = await confirmDialog(
      context,
      'Delete exam?',
      'Delete "${widget.paper["title"]}" and all scanned pages and grades for this exam?',
    );
    if (!ok) {
      return;
    }
    await widget.store.deletePaper(id);
    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _syncNow() async {
    if (!await Remote.isConfigured()) {
      if (mounted) {
        await showRemoteAiDialog(context);
        await load();
      }
      return;
    }
    setState(() => busy = true);
    try {
      await widget.store.sync();
      await load();
      if (mounted) {
        notice(context, widget.store.error ?? 'AI essay queue checked');
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Widget _studentCard(RowData c) {
    final studentId = c['student'] as int;
    final studentCode = c['student_code'] as String;
    final fullName = c['full_name'] as String;
    final grades = results[studentId] ?? const [];
    final missing = copies
        .where((p) => p['student'] == studentId && p['scanned'] == 0)
        .map((p) => (p['page'] as int) + 1)
        .toList();
    final total = questions.fold<num>(0, (n, q) => n + (q['marks'] as num));
    final score = grades.fold<num>(
      0,
      (n, g) => n + ((jsonDecode(g['result'] as String)['score'] as num?) ?? 0),
    );
    final pendingMcq = grades.where((g) {
      final q = questions[g['q'] as int] as Map<String, dynamic>;
      final res = jsonDecode(g['result'] as String) as Map<String, dynamic>;
      return q['kind'] == 'Choice' && res['needs_review'] == true;
    }).length;
    final allGraded = grades.length == questions.length && missing.isEmpty;

    final statusLines = <String>[
      if (allGraded)
        '$score / $total  (${total <= 0 ? "0.0" : (100 * score / total).toStringAsFixed(1)}%)'
      else
        'In progress • $score / $total so far',
      if (missing.isNotEmpty)
        'Missing page(s): ${missing.join(", ")}'
      else if (!allGraded)
        aiConfigured
            ? 'Waiting for AI essay grading'
            : 'Configure Remote AI to grade essays',
      if (pendingMcq > 0) '$pendingMcq MCQ need(s) review (scored 0)',
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SGCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StudentProfileScreen(
                        student: Student(
                          id: studentId,
                          studentCode: studentCode,
                          fullName: fullName,
                        ),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(fullName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      Text('ID: $studentCode', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                      const SizedBox(height: 4),
                      Text(statusLines.join('\n'), style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Print student PDF',
                onPressed: busy ? null : () => _exportStudentPdf(studentId),
                icon: const Icon(Icons.print_outlined),
              ),
              IconButton(
                tooltip: 'Share student PDF',
                onPressed: busy ? null : () => _exportStudentPdf(studentId, share: true),
                icon: const Icon(Icons.share_outlined),
              ),
              IconButton(
                tooltip: 'View graded breakdown',
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StudentPaperResultScreen(
                        paperId: id,
                        studentId: studentId,
                      ),
                    ),
                  );
                  await load();
                },
                icon: const Icon(Icons.chevron_right),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasEssays = questions.any((q) => q['kind'] != 'Choice');
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.paper['title'] as String),
        actions: [
          IconButton(
            tooltip: 'Scan pages',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Scan exam pages')),
                    body: const ScanScreen(),
                  ),
                ),
              );
              await load();
            },
            icon: const Icon(Icons.document_scanner_outlined),
          ),
          IconButton(
            tooltip: 'Sync AI grades',
            onPressed: busy ? null : _syncNow,
            icon: const Icon(Icons.sync),
          ),
          IconButton(
            tooltip: 'Delete exam',
            onPressed: busy ? null : _deleteExam,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          SGCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${widget.paper["subject"]} • ${questions.length} questions • ${pages.length} page(s)/student',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Every page QR contains the student’s name, ID, exam ID, and page number.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: busy || copies.isEmpty ? null : _exportAllStudentPdfs,
                    icon: const Icon(Icons.folder_zip_outlined),
                    label: const Text('Export all student PDFs'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy || copies.isEmpty ? null : () => _exportClassPdf(),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('Class PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy || copies.isEmpty ? null : () => _exportClassPdf(share: true),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share class PDF'),
                  ),
                  TextButton.icon(
                    onPressed: busy ? null : () => _exportClassPdf(key: true),
                    icon: const Icon(Icons.key_outlined),
                    label: const Text('Answer key PDF'),
                  ),
                ]),
              ],
            ),
          ),
          if (hasEssays && !aiConfigured) ...[
            const SizedBox(height: 10),
            SGCard(
              color: SGColors.tint(SGColors.review, 0.1),
              onTap: () async {
                await showRemoteAiDialog(context);
                await load();
              },
              child: const Row(children: [
                Icon(Icons.cloud_off, color: SGColors.review),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Remote AI is not configured. MCQ answers grade offline; tap here to connect AI for essays.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                Icon(Icons.chevron_right),
              ]),
            ),
          ],
          if (widget.store.error != null) ...[
            const SizedBox(height: 10),
            SGCard(
              color: SGColors.tint(SGColors.wrong, 0.08),
              child: Text(
                'AI sync waiting to retry: ${widget.store.error}',
                style: const TextStyle(color: SGColors.wrong, fontSize: 12),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Students (${copies.where((c) => c["page"] == 0).length})',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final c in copies.where((c) => c['page'] == 0)) _studentCard(c),
        ],
      ),
    );
  }
}

/// Detailed view of one student's exam result.
/// - MCQ questions: graded offline; double/ambiguous marks (score 0) can be resolved here.
/// - Essay/written questions: strictly read-only authoritative AI response (no teacher overrides).
class StudentPaperResultScreen extends StatefulWidget {
  const StudentPaperResultScreen({
    super.key,
    required this.paperId,
    required this.studentId,
  });

  final int paperId;
  final int studentId;

  @override
  State<StudentPaperResultScreen> createState() => _StudentPaperResultScreenState();
}

class _StudentPaperResultScreenState extends State<StudentPaperResultScreen> {
  RowData? _paper;
  Student? _student;
  List<RowData> _grades = [];
  List<RowData> _pages = [];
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
      final paper = await services.papers.paperById(widget.paperId);
      final student = await services.repo.studentById(widget.studentId);
      final grades = await services.papers.grades(widget.paperId, widget.studentId);
      final pageRows = await services.papers.pageImages(widget.paperId, widget.studentId);
      if (mounted) {
        setState(() {
          _paper = paper;
          _student = student;
          _grades = grades;
          _pages = pageRows;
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

  Future<void> _inspectQuestion(int qIndex, RowData q, RowData? gradeRow) async {
    final crops = await services.papers.crops(widget.paperId, widget.studentId, qIndex);
    if (!mounted) {
      return;
    }
    final isChoice = q['kind'] == 'Choice';
    final result = gradeRow == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(gradeRow['result'] as String) as Map);
    final needsMcqReview = isChoice &&
        result != null &&
        (result['needs_review'] == true ||
            (result['needs_review'] == null && result['estimated'] == true));

    if (needsMcqReview) {
      final resolved = await showMcqResolveSheet(
        context,
        paperId: widget.paperId,
        studentId: widget.studentId,
        questionIndex: qIndex,
        prompt: q['prompt'] as String,
        options: (q['options'] as List).map((e) => e.toString()).toList(),
        correctAnswer: q['answer'] as String,
        crops: crops,
      );
      if (resolved) {
        await _load();
      }
      return;
    }

    // Read-only authoritative view (essays are AI-only; clean MCQs are offline OMR).
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Question ${qIndex + 1} (${q["kind"]})'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(q['prompt'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              for (final crop in crops)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.black12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InteractiveViewer(
                    maxScale: 6,
                    child: Image.memory(
                      Uint8List.fromList((crop['crop'] as List).cast<int>()),
                    ),
                  ),
                ),
              if (result == null)
                const Text('Waiting for scan completion or AI essay grading.')
              else ...[
                Text(
                  isChoice
                      ? 'Graded offline (OpenCV MCQ)'
                      : 'Graded by AI API${result["model"] != null ? ' (${result["model"]})' : ''} — final score',
                  style: const TextStyle(fontSize: 12, color: SGColors.primary, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text('Score: ${result["score"]} / ${q["marks"]}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text('Read as: ${result["transcript"] ?? "-"}'),
                Text('Reference: ${q["answer"]}'),
                if (!isChoice) ...[
                  const SizedBox(height: 8),
                  const Text('Rubric breakdown:', style: TextStyle(fontWeight: FontWeight.w600)),
                  for (final (i, r) in (q['rubric'] as List).indexed)
                    Text(
                      '• ${(result["points"] is List && i < (result["points"] as List).length) ? result["points"][i] : "-"} / ${r["points"]}  ${r["label"]}',
                    ),
                ],
                if ((result['explanation'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(result['explanation'].toString()),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _paper == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Exam result')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null || _paper == null || _student == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Exam result')),
        body: ErrorView(message: _error ?? 'Result not found', onRetry: _load),
      );
    }

    final questions = (jsonDecode(_paper!['questions'] as String) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final byQ = {for (final g in _grades) g['q'] as int: g};
    final maxScore = questions.fold<double>(0, (s, q) => s + (q['marks'] as num).toDouble());
    final totalScore = _grades.fold<double>(
      0,
      (s, g) => s + ((jsonDecode(g['result'] as String)['score'] as num?) ?? 0).toDouble(),
    );
    final pct = maxScore <= 0 ? 0.0 : (totalScore * 100 / maxScore);
    final scannedPages = _pages.where((p) => p['scanned'] == 1).toList();
    final missingPages = _pages
        .where((p) => p['scanned'] != 1)
        .map((p) => (p['page'] as int) + 1)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(_paper!['title'] as String),
        actions: [
          if (scannedPages.any((p) => ((p['page_image_path'] as String?) ?? '').isNotEmpty))
            PopupMenuButton<RowData>(
              icon: const Icon(Icons.image_outlined),
              tooltip: 'Scanned pages',
              onSelected: (pRow) => openFullPageViewer(
                context,
                (pRow['page_image_path'] as String?) ?? '',
                'Page ${(pRow["page"] as int) + 1}',
              ),
              itemBuilder: (_) => [
                for (final pRow in scannedPages)
                  if (((pRow['page_image_path'] as String?) ?? '').isNotEmpty)
                    PopupMenuItem(
                      value: pRow,
                      child: Text('View page ${(pRow["page"] as int) + 1}'),
                    ),
              ],
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SGCard(
              child: Row(children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: SGColors.tint(SGColors.forPercentage(pct), 0.15),
                  child: Text(
                    '${pct.round()}%',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: SGColors.forPercentage(pct),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_student!.fullName,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      Text('ID: ${_student!.studentCode} • ${_paper!["subject"]}',
                          style: const TextStyle(color: Colors.black54, fontSize: 12)),
                      const SizedBox(height: 4),
                      Text(
                        'Score: $totalScore / $maxScore  •  Pages: ${scannedPages.length}/${_pages.length}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (missingPages.isNotEmpty)
                        Text(
                          'Missing page(s): ${missingPages.join(", ")}',
                          style: const TextStyle(color: SGColors.review, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < questions.length; i++)
              () {
                final q = questions[i];
                final g = byQ[i];
                final res = g == null
                    ? null
                    : Map<String, dynamic>.from(jsonDecode(g['result'] as String) as Map);
                final isChoice = q['kind'] == 'Choice';
                final needsReview = isChoice && res != null && res['needs_review'] == true;
                final subtitle = res == null
                    ? (isChoice ? 'Page not scanned yet' : 'Pending AI essay grading')
                    : needsReview
                        ? 'Double/ambiguous mark (0) • Tap to resolve'
                        : isChoice
                            ? 'Offline MCQ • Read: ${res["transcript"]}'
                            : 'AI final grade • Tap to inspect';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SGCard(
                    color: needsReview ? SGColors.tint(SGColors.review, 0.08) : Colors.white,
                    onTap: () => _inspectQuestion(i, q, g),
                    child: Row(children: [
                      Icon(
                        needsReview
                            ? Icons.rate_review
                            : isChoice
                                ? Icons.check_circle_outline
                                : Icons.auto_awesome,
                        color: needsReview
                            ? SGColors.review
                            : isChoice
                                ? SGColors.primary
                                : SGColors.secondary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Q${i + 1} • ${q["kind"]}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                color: needsReview ? SGColors.review : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        res == null ? '— / ${q["marks"]}' : '${res["score"]} / ${q["marks"]}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ]),
                  ),
                );
              }(),
          ],
        ),
      ),
    );
  }
}
