import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/pi_connection_manager.dart';
import '../services/settings_service.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';

/// Raspberry Pi Connection Settings. The Pi is an optional accessory: when
/// it is off, unreachable or disabled the app runs in Mobile-Only Mode.
class PiSettingsScreen extends StatefulWidget {
  const PiSettingsScreen({super.key});

  @override
  State<PiSettingsScreen> createState() => _PiSettingsScreenState();
}

class _PiSettingsScreenState extends State<PiSettingsScreen> {
  final s = services.settings;
  late bool _enabled = s.piEnabled;
  late final _addr = TextEditingController(text: s.piHost.isEmpty ? '' : '${s.piHost}:${s.piPort}');
  late double _timeout = s.piTimeoutSeconds.toDouble();

  @override
  void dispose() {
    _addr.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final parsed = SettingsService.parsePiAddress(_addr.text);
    if (_enabled && parsed == null) {
      showSnack(context, 'Enter the Raspberry Pi address, e.g. 192.168.1.50:8765', error: true);
      return;
    }
    await s.setPi(
      enabled: _enabled,
      host: parsed?.$1 ?? '',
      port: parsed?.$2 ?? 8765,
      timeoutSeconds: _timeout.round(),
    );
    await services.pi.configure(s.piConfig);
    if (!mounted) return;
    final pi = services.pi;
    if (!_enabled) {
      showSnack(context, 'Raspberry Pi disabled - Mobile-Only Mode');
    } else if (pi.connected) {
      showSnack(context, 'Connected to Raspberry Pi', color: SGColors.correct);
    } else {
      showSnack(context, '${pi.lastError ?? 'Raspberry Pi not reachable'} - Mobile-Only Mode active, retrying.',
          color: SGColors.review);
    }
  }

  void _cmd(String c) {
    final ok = services.pi.sendCommand(c);
    showSnack(context, ok ? 'Sent $c' : 'Raspberry Pi not connected', error: !ok);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Raspberry Pi')),
      body: ListenableBuilder(
        listenable: services.pi,
        builder: (context, _) {
          final pi = services.pi;
          return ListView(padding: const EdgeInsets.all(16), children: [
            const ModeBanner(),
            const SizedBox(height: 12),
            SGCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use Raspberry Pi accessory'),
                  subtitle: const Text('Optional. Detects paper and light, controls the LED.'),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _addr,
                  enabled: _enabled,
                  keyboardType: TextInputType.url,
                  decoration: sgInput('Raspberry Pi address', icon: Icons.router,
                      hint: '192.168.1.50:8765', helper: 'Printed by raspberry_controller.py at start-up'),
                ),
                const SizedBox(height: 12),
                Text('Connection timeout: ${_timeout.round()} s'),
                Slider(
                  value: _timeout,
                  min: 2,
                  max: 20,
                  divisions: 18,
                  label: '${_timeout.round()} s',
                  onChanged: _enabled ? (v) => setState(() => _timeout = v) : null,
                ),
                const Text('If the Pi does not answer in time, the app switches to Mobile-Only Mode automatically '
                    'and keeps retrying in the background.',
                    style: TextStyle(fontSize: 12, color: Colors.black54)),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: pi.state == PiLinkState.connecting ? null : _save,
                  icon: pi.state == PiLinkState.connecting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save),
                  label: const Text('Save & connect'),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            SGCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Live status', style: TextStyle(fontWeight: FontWeight.w700, color: SGColors.primary)),
                const SizedBox(height: 6),
                _row('Link', switch (pi.state) {
                  PiLinkState.disabled => 'Disabled',
                  PiLinkState.connecting => 'Connecting...',
                  PiLinkState.connected => 'Connected',
                  PiLinkState.disconnected => 'Disconnected',
                }, pi.connected),
                _row('Device', pi.deviceId ?? '-', pi.deviceId != null),
                _row('Paper', pi.connected ? (pi.paperPresent ? 'Detected' : 'Not detected') : '-', pi.paperPresent),
                _row('Light', pi.connected ? (pi.light == 'LOW_LIGHT' ? 'Low light' : pi.light == 'NORMAL_LIGHT' ? 'Normal' : 'Unknown') : '-',
                    pi.light == 'NORMAL_LIGHT'),
                _row('LED', pi.connected ? (pi.led ? 'ON' : 'OFF') : '-', pi.led),
                if (pi.lastError != null && !pi.connected)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(pi.lastError!, style: const TextStyle(fontSize: 12, color: SGColors.wrong)),
                  ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  OutlinedButton(onPressed: pi.connected ? () => _cmd('LED_ON') : null, child: const Text('LED on')),
                  OutlinedButton(onPressed: pi.connected ? () => _cmd('LED_OFF') : null, child: const Text('LED off')),
                  OutlinedButton(onPressed: pi.connected ? () => _cmd('LED_AUTO') : null, child: const Text('LED auto')),
                  TextButton.icon(
                    onPressed: s.piEnabled ? () => pi.connect() : null,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reconnect now'),
                  ),
                ]),
              ]),
            ),
            const SizedBox(height: 12),
            const SGCard(
              child: Text(
                'Phone and Raspberry Pi must be on the same Wi-Fi.\n'
                'On the Pi run:  python3 raspberry_controller.py\n'
                'Testing without a Pi: on a PC run  python hardware/sensor_simulator.py  and enter the PC\'s IP here.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ]);
        },
      ),
    );
  }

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
