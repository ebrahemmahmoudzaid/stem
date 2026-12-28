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
import 'student_profile_screen.dart';

/// Multi-page personalized exam scanner.
///
/// Decodes the page's student QR code (name, ID, exam, page, token) offline via OpenCV,
/// grades MCQ bubbles offline (marking double/ambiguous marks 0 for teacher review),
/// and queues written/essay crops for remote AI grading.
///
/// Optional Raspberry Pi control: when connected, shows paper/light state, provides
/// quick LED control, and supports auto-capture on PAPER_DETECTED. Continues working
/// seamlessly in Mobile-Only Mode if the Pi is disabled or disconnects.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  String? _camError;
  bool _camInitializing = false;

  File? _captured;
  bool _processing = false;
  String? _scanError;
  Map<String, dynamic>? _lastSaved;
  StreamSubscription? _hwSub;
  Timer? _pendingCapture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (!services.pi.connected || !services.pi.paperPresent) {
      _pendingCapture?.cancel();
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final cam = _cam;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _pendingCapture?.cancel();
      if (cam != null && cam.value.isInitialized) {
        _cam = null;
        cam.dispose();
        if (mounted) {
          setState(() {});
        }
      }
    } else if (state == AppLifecycleState.resumed && _cam == null && _captured == null) {
      _initCamera();
    }
  }

  ResolutionPreset get _preset {
    switch (services.settings.cameraResolution) {
      case 'medium':
        return ResolutionPreset.medium;
      case 'high':
        return ResolutionPreset.high;
      default:
        return ResolutionPreset.veryHigh;
    }
  }

  Future<CameraController> _openBackCamera(CameraDescription back, ResolutionPreset preset) async {
    final ctrl = CameraController(
      back,
      preset,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    try {
      await ctrl.initialize();
      return ctrl;
    } catch (_) {
      await ctrl.dispose();
      rethrow;
    }
  }

  Future<void> _initCamera() async {
    if (_camInitializing) {
      return;
    }
    setState(() {
      _camInitializing = true;
      _camError = null;
    });
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        throw CameraException('NoCamera', 'No camera found on this device');
      }
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      CameraController ctrl;
      try {
        ctrl = await _openBackCamera(back, _preset);
      } on CameraException catch (e) {
        final denied = e.code.contains('AccessDenied') || e.code.contains('Permission');
        if (denied || _preset == ResolutionPreset.high) {
          rethrow;
        }
        // Fallback to high resolution if a device rejects veryHigh.
        ctrl = await _openBackCamera(back, ResolutionPreset.high);
      }
      await ctrl
          .setFlashMode(services.settings.flash ? FlashMode.torch : FlashMode.off)
          .catchError((_) {});
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _cam = ctrl);
    } on CameraException catch (e) {
      if (!mounted) {
        return;
      }
      final denied = e.code.contains('AccessDenied') || e.code.contains('Permission');
      setState(() => _camError = denied
          ? 'Camera permission denied. Enable it in Android Settings > Apps > SmartGrade > Permissions, '
              'or pick an image from the gallery.'
          : 'Camera error: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) {
        setState(() => _camError = 'Camera error: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _camInitializing = false);
      }
    }
  }

  bool get _cameraReady =>
      _cam != null && _cam!.value.isInitialized && !_cam!.value.isTakingPicture;

  void _onHardwareEvent(Map<String, dynamic> ev) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    switch (ev['event']) {
      case 'PAPER_DETECTED':
        if (_processing || _captured != null) {
          // busy with a previous page
        } else if (!_cameraReady) {
          showSnack(context, 'Paper detected but the camera is not ready.', color: SGColors.review);
        } else if (services.settings.autoCapture) {
          _pendingCapture?.cancel();
          _pendingCapture = Timer(const Duration(milliseconds: 700), () {
            if (mounted &&
                ModalRoute.of(context)?.isCurrent == true &&
                WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
                services.pi.connected &&
                services.pi.paperPresent &&
                services.settings.autoCapture &&
                !_processing &&
                _cameraReady &&
                _captured == null) {
              _capture(autoProcess: true);
            }
          });
        } else {
          showSnack(context, 'Paper detected — tap the capture button.');
        }
        break;
      case 'LIGHT_STATUS':
        if (ev['status'] == 'LOW_LIGHT') {
          showSnack(
            context,
            'Low light detected — Pi LED switched ${ev['led'] == true ? 'ON' : 'OFF'}.',
            color: SGColors.review,
          );
        }
        break;
      case 'PAPER_REMOVED':
        break;
    }
  }

  Future<void> _capture({bool autoProcess = false}) async {
    _pendingCapture?.cancel();
    if (!_cameraReady || _processing || _captured != null) {
      return;
    }
    try {
      final x = await _cam!.takePicture();
      if (!mounted) {
        return;
      }
      setState(() {
        _captured = File(x.path);
        _scanError = null;
      });
      if (autoProcess) {
        await _processPage();
      }
    } on CameraException catch (e) {
      if (mounted) {
        showSnack(context, 'Capture failed: ${e.description ?? e.code}', error: true);
      }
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
      if (x == null || !mounted) {
        return;
      }
      setState(() {
        _captured = File(x.path);
        _scanError = null;
      });
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not open gallery: $e', error: true);
      }
    }
  }

  void _retake() {
    setState(() {
      _captured = null;
      _scanError = null;
    });
    if (_cam == null) {
      _initCamera();
    }
  }

  Future<void> _processPage() async {
    final img = _captured;
    if (img == null || _processing) {
      return;
    }
    setState(() {
      _processing = true;
      _scanError = null;
    });
    try {
      final saved = await services.papers.scan(img.path);
      unawaited(services.papers.sync());
      if (!mounted) {
        return;
      }
      setState(() => _lastSaved = saved);
      final missing = (saved['missing_pages'] as List).cast<int>();
      final reviewCount = (saved['mcq_needs_review'] as int?) ?? 0;
      showSnack(
        context,
        '${saved["full_name"]} (${saved["student_code"]}) • Page ${(saved["page"] as int) + 1}/${saved["total_pages"]} saved'
        '${reviewCount > 0 ? ' • $reviewCount MCQ review' : ''}'
        '${missing.isEmpty ? ' • Complete' : ' • Missing p.${missing.join(",")}' }',
        color: reviewCount > 0 ? SGColors.review : SGColors.correct,
      );
      _retake();
    } catch (e) {
      if (mounted) {
        setState(() => _scanError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _processing = false);
      }
    }
  }

  void _togglePiLed() {
    final next = services.pi.led ? 'LED_OFF' : 'LED_ON';
    final ok = services.pi.sendCommand(next);
    showSnack(
      context,
      ok ? 'Sent $next to Raspberry Pi' : 'Raspberry Pi not connected',
      error: !ok,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _header(),
      if (_lastSaved != null) _lastSavedBanner(_lastSaved!),
      Expanded(child: _preview()),
      _actions(),
    ]);
  }

  Widget _header() {
    final hw = services.pi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Frame the student QR code and all 4 black corner squares. Scan pages in any order.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Flexible(
              child: ModeIndicator(
                compact: hw.connected,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PiSettingsScreen()),
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (hw.connected) ...[
              _statusChip(
                hw.paperPresent ? 'Paper' : 'No paper',
                hw.paperPresent ? SGColors.correct : SGColors.unanswered,
                Icons.description,
              ),
              const SizedBox(width: 6),
              _statusChip(
                hw.light == 'LOW_LIGHT' ? 'Low light' : 'Light OK',
                hw.light == 'LOW_LIGHT' ? SGColors.review : SGColors.correct,
                Icons.light_mode,
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: _togglePiLed,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: SGColors.tint(hw.led ? SGColors.review : SGColors.primary, 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                      hw.led ? Icons.lightbulb : Icons.lightbulb_outline,
                      size: 14,
                      color: hw.led ? SGColors.review : SGColors.primary,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      hw.led ? 'LED ON' : 'LED',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: hw.led ? SGColors.review : SGColors.primary,
                      ),
                    ),
                  ]),
                ),
              ),
            ],
            const Spacer(),
            if (services.settings.autoCapture && hw.connected)
              const Text(
                'AUTO',
                style: TextStyle(fontSize: 11, color: SGColors.primary, fontWeight: FontWeight.w700),
              ),
          ]),
        ],
      ),
    );
  }

  Widget _lastSavedBanner(Map<String, dynamic> saved) {
    final missing = (saved['missing_pages'] as List).cast<int>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: SGCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        color: SGColors.tint(SGColors.correct, 0.08),
        child: Row(children: [
          const Icon(Icons.qr_code_2, color: SGColors.correct, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${saved["full_name"]} (${saved["student_code"]}) • Page ${(saved["page"] as int) + 1}/${saved["total_pages"]}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  missing.isEmpty
                      ? '${saved["title"]} — all pages scanned'
                      : '${saved["title"]} — missing page(s): ${missing.join(", ")}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StudentProfileScreen(
                  student: Student(
                    id: saved['student'] as int,
                    studentCode: saved['student_code'] as String,
                    fullName: saved['full_name'] as String,
                  ),
                ),
              ),
            ),
            child: const Text('History'),
          ),
        ]),
      ),
    );
  }

  Widget _statusChip(String label, Color color, IconData icon) => Flexible(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: SGColors.tint(color, 0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color),
              ),
            ),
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
          child: Text(
            'Fit the 4 black corner squares & QR code inside the frame',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
          ),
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
        if (_processing)
          Container(
            color: Colors.black54,
            child: const Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(color: SGColors.secondary),
                SizedBox(height: 12),
                Text('Reading QR & grading MCQs offline…', style: TextStyle(color: Colors.white)),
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
          if (_scanError != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: SGColors.tint(SGColors.wrong, 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(_scanError!, style: const TextStyle(color: SGColors.wrong)),
            ),
          if (_processing) const LinearProgressIndicator(),
          const SizedBox(height: 6),
          if (_captured == null)
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              IconButton.filledTonal(
                iconSize: 28,
                tooltip: 'Pick from gallery',
                onPressed: _processing ? null : _pickGallery,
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
                tooltip: 'Raspberry Pi settings',
                onPressed: _processing
                    ? null
                    : () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const PiSettingsScreen()),
                        ),
                icon: const Icon(Icons.settings_remote),
              ),
            ])
          else
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _processing ? null : _retake,
                  icon: const Icon(Icons.replay),
                  label: const Text('Retake'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _processing ? null : _processPage,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan & grade page'),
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
