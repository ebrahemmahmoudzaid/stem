import 'package:flutter/material.dart';

import '../papers/screen.dart';
import '../papers/store.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';
import 'pi_settings_screen.dart';

/// Application settings: Raspberry Pi accessory, on-device OpenCV status,
/// Remote AI API for essay grading, and camera preferences.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic>? _engine;
  Map<String, dynamic> _aiConfig = {};

  @override
  void initState() {
    super.initState();
    services.settings.addListener(_refresh);
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final engine = await services.papers.engineStatus();
    final ai = await Remote.config();
    if (mounted) {
      setState(() {
        _engine = engine;
        _aiConfig = ai;
      });
    }
  }

  @override
  void dispose() {
    services.settings.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = services.settings;
    final cvOk = _engine?['opencv'] == true;
    final aiUrl = (_aiConfig['url'] as String?) ?? '';
    final aiConnected = aiUrl.startsWith('https://') && ((_aiConfig['token'] as String?) ?? '').isNotEmpty;

    return ListView(padding: const EdgeInsets.all(16), children: [
      _section('Raspberry Pi accessory', Icons.hub),
      ModeBanner(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PiSettingsScreen()),
        ),
      ),
      const SizedBox(height: 16),
      _section('On-device processing (offline)', Icons.memory),
      SGCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(
              _engine == null ? Icons.hourglass_empty : (cvOk ? Icons.check_circle : Icons.error),
              color: _engine == null
                  ? Colors.black38
                  : (cvOk ? SGColors.correct : SGColors.wrong),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _engine == null
                    ? 'Checking OpenCV engine...'
                    : cvOk
                        ? 'OpenCV ${_engine!['version']} ready (${_engine!['engine']})'
                        : 'OpenCV not available: ${_engine!['error'] ?? 'native library failed to load'}',
              ),
            ),
          ]),
          const SizedBox(height: 6),
          const Text(
            'Per-student PDF generation, student QR verification, MCQ grading, and the SQLite student database all run offline on this phone.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      _section('Remote AI API (essay grading)', Icons.auto_awesome),
      SGCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(
              aiConnected ? Icons.cloud_done : Icons.cloud_off,
              color: aiConnected ? SGColors.correct : SGColors.review,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                aiConnected ? 'Connected: $aiUrl' : 'Not configured — essays wait until connected',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          const Text(
            'Essay answers are graded strictly by the AI API response (no teacher overrides stored).',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () async {
              await showRemoteAiDialog(context);
              await _loadStatus();
            },
            icon: const Icon(Icons.settings_outlined),
            label: Text(aiConnected ? 'Edit Remote AI settings' : 'Configure Remote AI'),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      _section('Camera', Icons.photo_camera),
      SGCard(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(children: [
          SwitchListTile(
            title: const Text('Auto-capture on PAPER_DETECTED'),
            subtitle: const Text('Only when the Raspberry Pi is connected'),
            value: s.autoCapture,
            onChanged: s.setAutoCapture,
          ),
          SwitchListTile(
            title: const Text('Torch while scanning'),
            subtitle: const Text('Applied next time the Scan screen opens'),
            value: s.flash,
            onChanged: s.setFlash,
          ),
          ListTile(
            title: const Text('Resolution'),
            trailing: DropdownButton<String>(
              value: s.cameraResolution,
              items: const [
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'high', child: Text('High (720p)')),
                DropdownMenuItem(value: 'veryHigh', child: Text('Very high (1080p)')),
              ],
              onChanged: (v) => s.setCameraResolution(v ?? 'veryHigh'),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 24),
      const Center(
        child: Text(
          'SmartGrade • English Exams • Offline MCQ + AI Essay Grading',
          style: TextStyle(color: Colors.black45, fontSize: 12),
        ),
      ),
    ]);
  }

  Widget _section(String t, IconData i) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 4),
        child: Row(children: [
          Icon(i, color: SGColors.primary, size: 20),
          const SizedBox(width: 8),
          Text(
            t,
            style: const TextStyle(fontWeight: FontWeight.w700, color: SGColors.primary, fontSize: 16),
          ),
        ]),
      );
}
