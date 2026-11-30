import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_state.dart';
import '../services/settings_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _url = TextEditingController(text: services.settings.backendUrl);
  bool _testing = false;
  String? _serverStatus;
  bool? _serverOk;
  Map<String, dynamic>? _hwStatus;

  @override
  void initState() {
    super.initState();
    services.settings.addListener(_refresh);
    services.hardware.addListener(_refresh);
    _test(silent: true);
  }

  @override
  void dispose() {
    services.settings.removeListener(_refresh);
    services.hardware.removeListener(_refresh);
    _url.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final url = SettingsService.normalizeUrl(_url.text);
    final host = Uri.tryParse(url)?.host ?? '';
    if (host == 'localhost' || host == '127.0.0.1') {
      showSnack(
          context, '"localhost" on a phone means the phone itself. Use your PC\'s Wi-Fi IP (run ipconfig on Windows).',
          color: SGColors.review);
    }
    await services.settings.setBackendUrl(url);
    _url.text = services.settings.backendUrl;
    services.hardware.connect();
    await _test();
  }

  Future<void> _test({bool silent = false}) async {
    setState(() => _testing = true);
    try {
      final h = await services.api.health();
      final hw = await services.api.hardwareStatus();
      if (!mounted) return;
      setState(() {
        _serverOk = true;
        _serverStatus = 'Connected - ${h['service']} (${h['status']})';
        _hwStatus = hw;
      });
      if (!silent) showSnack(context, 'Server reachable', color: SGColors.correct);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _serverOk = false;
        _serverStatus = e.toString();
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _led(String cmd) {
    services.hardware.sendCommand(cmd);
    showSnack(context, 'Sent $cmd to Raspberry Pi');
  }

  @override
  Widget build(BuildContext context) {
    final s = services.settings;
    final hw = services.hardware;
    final devices = (_hwStatus?['devices'] as List?) ?? const [];
    return ListView(padding: const EdgeInsets.all(16), children: [
      _section('Backend server', Icons.dns),
      SGCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: sgInput('Server URL',
                icon: Icons.link,
                hint: 'http://192.168.1.10:8000',
                helper: 'Your Windows PC\'s LAN IP. Same Wi-Fi as the phone.'),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                  onPressed: _testing ? null : _save, icon: const Icon(Icons.save), label: const Text('Save')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _testing ? null : () => _test(),
                icon: _testing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering),
                label: const Text('Test'),
              ),
            ),
          ]),
          if (_serverStatus != null) ...[
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(_serverOk == true ? Icons.check_circle : Icons.error,
                  color: _serverOk == true ? SGColors.correct : SGColors.wrong),
              const SizedBox(width: 8),
              Expanded(child: Text(_serverStatus!)),
            ]),
          ],
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => launchUrl(services.api.templatePdfUri(), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.download),
            label: const Text('Download printable bubble sheet (PDF)'),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      _section('Raspberry Pi & hardware', Icons.memory),
      SGCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _row('Live link (WebSocket)', hw.connected ? 'Connected' : 'Disconnected', hw.connected),
          _row('Raspberry Pi', hw.devicesOnline > 0 ? '${hw.devicesOnline} online' : 'Not connected',
              hw.devicesOnline > 0),
          _row('Paper', hw.paperPresent ? 'Detected' : 'Not detected', hw.paperPresent),
          _row('Light', hw.light == 'UNKNOWN' ? 'Unknown' : (hw.light == 'LOW_LIGHT' ? 'Low light' : 'Normal'),
              hw.light == 'NORMAL_LIGHT'),
          _row('LED', hw.led ? 'ON' : 'OFF', hw.led),
          for (final d in devices)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  '- ${(d as Map)['device_id']}: ${d['connected'] == true ? 'online' : 'offline'}'
                  '${d['last_seen'] != null ? ', last seen ${d['last_seen']}' : ''}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton(onPressed: hw.connected ? () => _led('LED_ON') : null, child: const Text('LED on')),
            OutlinedButton(onPressed: hw.connected ? () => _led('LED_OFF') : null, child: const Text('LED off')),
            OutlinedButton(onPressed: hw.connected ? () => _led('LED_AUTO') : null, child: const Text('LED auto')),
            TextButton.icon(
                onPressed: () => hw.connect(), icon: const Icon(Icons.refresh), label: const Text('Reconnect')),
          ]),
          if (hw.lastEvent != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Last event: ${hw.lastEvent!['event']}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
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
            subtitle: const Text('Take the photo automatically when the Pi detects a sheet'),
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
              onChanged: (v) => s.setCameraResolution(v ?? 'high'),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 24),
      const Center(
          child: Text('SmartGrade v1.0 - OpenCV OMR + rule-based grading',
              style: TextStyle(color: Colors.black45, fontSize: 12))),
    ]);
  }

  Widget _section(String t, IconData i) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 4),
        child: Row(children: [
          Icon(i, color: SGColors.primary, size: 20),
          const SizedBox(width: 8),
          Text(t, style: const TextStyle(fontWeight: FontWeight.w700, color: SGColors.primary, fontSize: 16)),
        ]),
      );

  Widget _row(String k, String v, bool ok) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Icon(Icons.circle, size: 10, color: ok ? SGColors.correct : SGColors.unanswered),
          const SizedBox(width: 8),
          Expanded(child: Text(k)),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );
}
