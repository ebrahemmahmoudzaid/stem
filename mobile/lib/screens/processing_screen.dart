import 'dart:io';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../scan/scan_pipeline.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'result_detail_screen.dart';

/// OMR Processing: runs the on-device pipeline and shows each step.
/// The captured image is already saved on the device, so a failure (or a
/// Raspberry Pi disconnect) never loses it - the user can simply retry.
class ProcessingScreen extends StatefulWidget {
  const ProcessingScreen({super.key, required this.image, required this.exam, this.studentId, this.source = 'manual'});
  final File image;
  final Exam exam;
  final int? studentId;
  final String source;

  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
  ScanStage? _stage;
  String? _error;
  late File _image = widget.image;
  final _done = <ScanStage>{};

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _error = null;
      _done.clear();
      _stage = null;
    });
    try {
      final result = await services.pipeline.run(
        image: _image,
        exam: widget.exam,
        studentId: widget.studentId,
        source: widget.source,
        onStage: (s) {
          if (!mounted) return;
          setState(() {
            if (_stage != null) _done.add(_stage!);
            _stage = s;
          });
        },
      );
      if (!mounted) return;
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => ResultDetailScreen(resultId: result.id, initial: result)));
    } on ScanException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        if (e.keptImagePath != null) _image = File(e.keptImagePath!);
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Unexpected error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = ScanStage.values.where((s) => s != ScanStage.done).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('OMR Processing')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SGCard(
          padding: EdgeInsets.zero,
          child: SizedBox(height: 260, child: Image.file(_image, fit: BoxFit.contain)),
        ),
        const SizedBox(height: 12),
        SGCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${widget.exam.title} - ${widget.exam.totalQuestions} questions',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const Text('Processed on this phone (OpenCV) - no internet or server needed',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
            const Divider(),
            for (final s in steps) _stepRow(s),
          ]),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          SGCard(
            color: SGColors.tint(SGColors.wrong, 0.08),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.error_outline, color: SGColors.wrong),
                SizedBox(width: 8),
                Text('Could not grade this sheet', style: TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 6),
              Text(_error!),
              const SizedBox(height: 6),
              const Text('The photo is saved on the device.', style: TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Retake'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(onPressed: _run, icon: const Icon(Icons.refresh), label: const Text('Retry')),
                ),
              ]),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _stepRow(ScanStage s) {
    final done = _done.contains(s);
    final active = _stage == s && _error == null;
    final failed = _stage == s && _error != null;
    Widget lead;
    if (done) {
      lead = const Icon(Icons.check_circle, color: SGColors.correct, size: 22);
    } else if (failed) {
      lead = const Icon(Icons.cancel, color: SGColors.wrong, size: 22);
    } else if (active) {
      lead = const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5));
    } else {
      lead = const Icon(Icons.radio_button_unchecked, color: Colors.black26, size: 22);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        lead,
        const SizedBox(width: 12),
        Expanded(
          child: Text(s.label,
              style: TextStyle(
                  fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                  color: done || active ? Colors.black87 : Colors.black45)),
        ),
      ]),
    );
  }
}
