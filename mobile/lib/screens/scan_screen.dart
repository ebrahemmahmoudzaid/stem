import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';
import 'pi_settings_screen.dart';
import 'processing_screen.dart';

/// Capture a bubble sheet with the phone camera (or pick from gallery),
/// read the sheet locally and queue written responses for remote grading.
///
/// Hardware integration: when the Raspberry Pi reports PAPER_DETECTED and
/// auto-capture is enabled (and an exam is selected and the camera is
/// ready) the photo is taken automatically. Otherwise the user is notified
/// and captures manually. Manual capture always works, even offline.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.integrated = false});
  final bool integrated;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  String? _camError;
  bool _camInitializing = false;

  List<Exam> _exams = [];
  List<Student> _students = [];
  Exam? _exam;
  Student? _student; // null -> read Student ID bubbles from the sheet
  String? _loadError;

  File? _captured;
  bool _uploading = false;
  String? _uploadError;
  StreamSubscription? _hwSub;
  Timer? _pendingCapture;
  String _source = 'manual'; // manual | auto | gallery

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.integrated) _loadLists();
    _initCamera();
    _hwSub = services.pi.events.listen(_onHardwareEvent);
    services.pi.addListener(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pendingCapture?.cancel();
    _hwSub?.cancel();
    services.pi.removeListener(_refresh);
    _cam?.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!services.pi.connected || !services.pi.paperPresent) _pendingCapture?.cancel();
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final cam = _cam;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _pendingCapture?.cancel();
      if (cam != null && cam.value.isInitialized) {
        _cam = null;
        cam.dispose();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed && _cam == null && _captured == null) {
      _initCamera();
    }
  }

  ResolutionPreset get _preset {
    if (widget.integrated) return ResolutionPreset.veryHigh;
    switch (services.settings.cameraResolution) {
      case 'medium':
        return ResolutionPreset.medium;
      case 'veryHigh':
        return ResolutionPreset.veryHigh;
      default:
        return ResolutionPreset.high;
    }
  }

  Future<void> _initCamera() async {
    if (_camInitializing) return;
    setState(() {
      _camInitializing = true;
      _camError = null;
    });
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw CameraException('NoCamera', 'No camera found on this device');
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final ctrl = CameraController(back, _preset, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await ctrl.initialize(); // triggers the Android runtime CAMERA permission prompt
      await ctrl.setFlashMode(services.settings.flash ? FlashMode.torch : FlashMode.off).catchError((_) {});
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _cam = ctrl);
    } on CameraException catch (e) {
      if (!mounted) return;
      final denied = e.code.contains('AccessDenied') || e.code.contains('Permission');
      setState(() => _camError = denied
          ? 'Camera permission denied. Enable it in Android Settings > Apps > SmartGrade > Permissions, '
              'or pick an image from the gallery.'
          : 'Camera error: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) setState(() => _camError = 'Camera error: $e');
    } finally {
      if (mounted) setState(() => _camInitializing = false);
    }
  }

  Future<void> _loadLists() async {
    try {
      final exams = await services.repo.exams();
      final students = await services.repo.students();
      if (!mounted) return;
      setState(() {
        _exams = exams.where((e) => e.hasAnswerKey).toList();
        _students = students;
        _loadError = null;
        if (_exam != null) _exam = _exams.where((e) => e.id == _exam!.id).firstOrNull;
        _exam ??= _exams.isNotEmpty ? _exams.first : null;
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  bool get _cameraReady => _cam != null && _cam!.value.isInitialized && !_cam!.value.isTakingPicture;

  void _onHardwareEvent(Map<String, dynamic> ev) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    switch (ev['event']) {
      case 'PAPER_DETECTED':
        if (!widget.integrated && _exam == null) {
          showSnack(context, 'Paper detected - select an exam first.', color: SGColors.review);
        } else if (_uploading || _captured != null) {
          // busy with a previous sheet
        } else if (!_cameraReady) {
          showSnack(context, 'Paper detected but the camera is not ready.', color: SGColors.review);
        } else if (services.settings.autoCapture) {
          _pendingCapture?.cancel();
          _pendingCapture = Timer(const Duration(milliseconds: 700), () {
            if (mounted && ModalRoute.of(context)?.isCurrent == true &&
                WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
                services.pi.connected && services.pi.paperPresent && services.settings.autoCapture &&
                !_uploading && _cameraReady && _captured == null) {
              _capture(autoUpload: true);
            }
          });
        } else {
          showSnack(context, 'Paper detected - tap the capture button.');
        }
        break;
      case 'LIGHT_STATUS':
        if (ev['status'] == 'LOW_LIGHT') {
          showSnack(context, 'Low light detected - the LED has been switched ${ev['led'] == true ? 'ON' : 'OFF'}.',
              color: SGColors.review);
        }
        break;
      case 'PAPER_REMOVED':
        break;
    }
  }

  Future<void> _capture({bool autoUpload = false}) async {
    _pendingCapture?.cancel();
    if (!_cameraReady || _uploading || _captured != null) return;
    try {
      final x = await _cam!.takePicture();
      if (!mounted) return;
      setState(() {
        _captured = File(x.path);
        _uploadError = null;
        _source = autoUpload ? 'auto' : 'manual';
      });
      if (autoUpload) _upload();
    } on CameraException catch (e) {
      if (mounted) showSnack(context, 'Capture failed: ${e.description ?? e.code}', error: true);
    }
  }

  Future<void> _pickGallery() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 3200,
        maxHeight: 3200,
        imageQuality: 96,
      );
      if (x == null || !mounted) return;
      setState(() {
        _captured = File(x.path);
        _uploadError = null;
        _source = 'gallery';
      });
    } catch (e) {
      if (mounted) showSnack(context, 'Could not open gallery: $e', error: true);
    }
  }

  void _retake() {
    setState(() {
      _captured = null;
      _uploadError = null;
    });
    if (_cam == null) _initCamera();
  }

  /// Hands the photo to the on-device pipeline (OMR Processing screen).
  /// Independent of the Raspberry Pi: a disconnect during processing has no effect.
  Future<void> _upload() async {
    final img = _captured;
    if (img == null || _uploading) return;
    if (widget.integrated) {
      setState(() => _uploading = true);
      try {
        final copy = await services.papers.scan(img.path);
        unawaited(services.papers.sync());
        if (!mounted) return;
        showSnack(context, '${copy["full_name"]} • ${copy["title"]} • Page ${copy["page"] + 1} saved');
        _retake();
      } catch (e) {
        if (mounted) setState(() => _uploadError = e.toString());
      } finally {
        if (mounted) setState(() => _uploading = false);
      }
      return;
    }
    if (!widget.integrated && _exam == null) {
      showSnack(context, 'Select an exam first.', error: true);
      return;
    }
    setState(() => _uploading = true);
    // Release the camera while processing to save memory/battery.
    final cam = _cam;
    _cam = null;
    await cam?.dispose();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProcessingScreen(image: img, exam: _exam!, studentId: _student?.id, source: _source),
      ),
    );
    if (!mounted) return;
    setState(() => _uploading = false);
    _retake();
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _selectors(),
      Expanded(child: _preview()),
      _actions(),
    ]);
  }

  Widget _selectors() {
    if (_loadError != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: SGCard(
          color: SGColors.tint(SGColors.wrong, 0.08),
          child: Row(children: [
            const Icon(Icons.error_outline, color: SGColors.wrong),
            const SizedBox(width: 8),
            Expanded(child: Text(_loadError!, maxLines: 3, overflow: TextOverflow.ellipsis)),
            IconButton(onPressed: _loadLists, icon: const Icon(Icons.refresh)),
          ]),
        ),
      );
    }
    final hw = services.pi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(children: [
        if (widget.integrated)
          const Text('Scan the QR code and all four corner squares.')
        else ...[
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                value: _exam?.id,
                decoration: sgInput('Exam', icon: Icons.assignment),
                hint: Text(_exams.isEmpty ? 'No exam with answer key' : 'Select exam'),
                items: [
                  for (final e in _exams)
                    DropdownMenuItem(
                        value: e.id, child: Text('${e.title} (${e.totalQuestions}Q)', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _uploading ? null : (id) => setState(() => _exam = _exams.firstWhere((e) => e.id == id)),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            isExpanded: true,
            value: _student?.id ?? -1,
            decoration: sgInput('Student', icon: Icons.person),
            items: [
              const DropdownMenuItem(value: -1, child: Text('Read Student ID from sheet')),
              for (final s in _students)
                DropdownMenuItem(
                    value: s.id, child: Text('${s.fullName} (${s.studentCode})', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _uploading
                ? null
                : (id) => setState(() => _student = id == -1 ? null : _students.firstWhere((s) => s.id == id)),
          ),
        ],
        const SizedBox(height: 6),
        Row(children: [
          Flexible(
            child: ModeIndicator(
              compact: hw.connected,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PiSettingsScreen())),
            ),
          ),
          const SizedBox(width: 6),
          if (hw.connected) ...[
            _statusChip(hw.paperPresent ? 'Paper in place' : 'No paper',
                hw.paperPresent ? SGColors.correct : SGColors.unanswered, Icons.description),
            const SizedBox(width: 6),
            _statusChip(hw.light == 'LOW_LIGHT' ? 'Low light${hw.led ? ' (LED on)' : ''}' : 'Light OK',
                hw.light == 'LOW_LIGHT' ? SGColors.review : SGColors.correct, Icons.light_mode),
          ],
          const Spacer(),
          if (services.settings.autoCapture && hw.connected)
            const Text('AUTO', style: TextStyle(fontSize: 11, color: SGColors.primary, fontWeight: FontWeight.w700)),
        ]),
      ]),
    );
  }

  Widget _statusChip(String label, Color color, IconData icon) => Flexible(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: SGColors.tint(color, 0.12), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: color))),
          ]),
        ),
      );

  Widget _preview() {
    Widget child;
    if (_captured != null) {
      child = Image.file(_captured!, fit: BoxFit.contain);
    } else if (_cam != null && _cam!.value.isInitialized) {
      child = Stack(fit: StackFit.expand, children: [
        Center(
          child: _cam!.value.aspectRatio > 0
              ? AspectRatio(aspectRatio: 1 / _cam!.value.aspectRatio, child: CameraPreview(_cam!))
              : CameraPreview(_cam!),
        ),
        IgnorePointer(child: CustomPaint(painter: _SheetGuidePainter())),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 8,
          child: Text('Fit the 4 black corner squares inside the frame',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)])),
        ),
      ]);
    } else if (_camError != null) {
      child = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.no_photography, color: Colors.white70, size: 48),
            const SizedBox(height: 8),
            Text(_camError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
              onPressed: _initCamera,
              child: const Text('Try again'),
            ),
          ]),
        ),
      );
    } else {
      child = const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        child,
        if (_uploading)
          Container(
            color: Colors.black54,
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: SGColors.secondary),
                const SizedBox(height: 12),
                const Text('Processing on this phone...', style: TextStyle(color: Colors.white)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _actions() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_uploadError != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration:
                  BoxDecoration(color: SGColors.tint(SGColors.wrong, 0.1), borderRadius: BorderRadius.circular(12)),
              child: Text(_uploadError!, style: const TextStyle(color: SGColors.wrong)),
            ),
          if (_uploading) const LinearProgressIndicator(),
          const SizedBox(height: 6),
          if (_captured == null)
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              IconButton.filledTonal(
                iconSize: 28,
                tooltip: 'Pick from gallery',
                onPressed: _uploading ? null : _pickGallery,
                icon: const Icon(Icons.photo_library_outlined),
              ),
              SizedBox(
                width: 76,
                height: 76,
                child: FilledButton(
                  style: FilledButton.styleFrom(shape: const CircleBorder(), padding: EdgeInsets.zero),
                  onPressed: _cameraReady ? () => _capture() : null,
                  child: const Icon(Icons.camera_alt, size: 34),
                ),
              ),
              IconButton.filledTonal(
                iconSize: 28,
                tooltip: widget.integrated ? 'Raspberry Pi settings' : 'Reload exams & students',
                onPressed: _uploading ? null : widget.integrated
                    ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PiSettingsScreen()))
                    : _loadLists,
                icon: Icon(widget.integrated ? Icons.settings_remote : Icons.refresh),
              ),
            ])
          else
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _uploading ? null : _retake,
                  icon: const Icon(Icons.replay),
                  label: const Text('Retake'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _uploading || (!widget.integrated && _exam == null) ? null : _upload,
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(widget.integrated ? 'Save page' : 'Grade sheet'),
                ),
              ),
            ]),
        ]),
      ),
    );
  }
}

/// Draws an A4-proportioned guide frame with corner marks.
class _SheetGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const ratio = 210 / 297;
    var h = size.height * 0.9;
    var w = h * ratio;
    if (w > size.width * 0.9) {
      w = size.width * 0.9;
      h = w / ratio;
    }
    final r = Rect.fromCenter(center: size.center(Offset.zero), width: w, height: h);
    final p = Paint()
      ..color = SGColors.secondary
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    const l = 28.0;
    for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      final dx = c.dx == r.left ? l : -l;
      final dy = c.dy == r.top ? l : -l;
      canvas.drawLine(c, c.translate(dx, 0), p);
      canvas.drawLine(c, c.translate(0, dy), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
