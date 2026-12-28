import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'student_profile_screen.dart';

class StudentsScreen extends StatefulWidget {
  const StudentsScreen({super.key});

  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  List<StudentSummary> _students = [];
  bool _loading = true;
  String? _error;
  final _search = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final s = await services.repo.studentSummaries(search: _search.text.trim());
      if (mounted) {
        setState(() {
          _students = s;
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

  Future<void> _edit([Student? s]) async {
    final code = TextEditingController(text: s?.studentCode);
    final name = TextEditingController(text: s?.fullName);
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(s == null ? 'Add student' : 'Edit student'),
        content: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: code,
              decoration: sgInput(
                'Student ID',
                icon: Icons.badge,
                helper: 'Printed in the student QR code, e.g. 202401',
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) {
                  return 'Required';
                }
                if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(t)) {
                  return 'Letters, digits, - or _ only';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: sgInput('Full name', icon: Icons.person),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) {
                return;
              }
              try {
                if (s == null) {
                  await services.repo.createStudent(code.text.trim(), name.text.trim());
                } else {
                  await services.repo.updateStudent(s.id, code.text.trim(), name.text.trim());
                }
                if (c.mounted) {
                  Navigator.pop(c, true);
                }
              } catch (e) {
                if (c.mounted) {
                  showSnack(c, e.toString(), error: true);
                }
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      if (mounted) {
        showSnack(context, s == null ? 'Student added' : 'Student updated', color: SGColors.correct);
      }
      await _load();
    }
  }

  Future<void> _delete(Student s) async {
    if (!await confirmDialog(
      context,
      'Delete student?',
      'Delete ${s.fullName} and all their personalized exam papers, scans, and grades?',
    )) {
      return;
    }
    try {
      await services.repo.deleteStudent(s.id);
      await _load();
    } catch (e) {
      if (mounted) {
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.person_add),
        label: const Text('Add student'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _search,
            decoration: sgInput('Search by name or ID', icon: Icons.search),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350), _load);
            },
          ),
        ),
        Expanded(child: _body()),
      ]),
    );
  }

  Widget _body() {
    if (_loading && _students.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    if (_students.isEmpty) {
      return const EmptyView(
        icon: Icons.people_outline,
        message: 'No students yet.\nTap "Add student" to build your offline SQLite roster.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        itemCount: _students.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final summary = _students[i];
          final s = summary.student;
          final avgText = summary.averagePercentage == null
              ? '${summary.assignedExams} exam${summary.assignedExams == 1 ? '' : 's'}'
              : '${summary.completedExams}/${summary.assignedExams} exams • Avg ${summary.averagePercentage!.toStringAsFixed(1)}%';
          return SGCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => StudentProfileScreen(student: s)),
              );
              await _load();
            },
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: SGColors.tint(SGColors.secondary, 0.25),
                child: Text(
                  s.fullName.isNotEmpty ? s.fullName[0].toUpperCase() : '?',
                  style: const TextStyle(color: SGColors.primary, fontWeight: FontWeight.w700),
                ),
              ),
              title: Text(s.fullName, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('ID: ${s.studentCode} • $avgText'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Edit student',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(s),
                ),
                IconButton(
                  tooltip: 'Delete student',
                  icon: const Icon(Icons.delete_outline, color: SGColors.wrong),
                  onPressed: () => _delete(s),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}
