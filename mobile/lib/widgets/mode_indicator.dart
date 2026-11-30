import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/pi_connection_manager.dart';
import '../theme.dart';

({String label, String detail, Color color, IconData icon}) modeInfo(PiConnectionManager pi) {
  switch (pi.mode) {
    case OperatingMode.piConnected:
      return (
        label: 'Raspberry Pi Connected',
        detail: 'Paper & light sensors active. Manual capture always available.',
        color: SGColors.correct,
        icon: Icons.sensors,
      );
    case OperatingMode.piDisconnected:
      return (
        label: pi.state == PiLinkState.connecting ? 'Connecting to Raspberry Pi...' : 'Raspberry Pi Disconnected',
        detail: 'Mobile-Only Mode active - scanning and grading work normally.',
        color: SGColors.review,
        icon: pi.state == PiLinkState.connecting ? Icons.sync : Icons.sensors_off,
      );
    case OperatingMode.mobileOnly:
      return (
        label: 'Mobile-Only Mode',
        detail: 'Phone camera only. Raspberry Pi is optional.',
        color: SGColors.secondary,
        icon: Icons.smartphone,
      );
  }
}

/// Compact operating-mode chip; rebuilds on Pi state changes.
class ModeIndicator extends StatelessWidget {
  const ModeIndicator({super.key, this.compact = false, this.onTap, this.dark = false});
  final bool compact;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: services.pi,
      builder: (context, _) {
        final i = modeInfo(services.pi);
        final fg = dark ? Colors.white : i.color;
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: dark ? Colors.white.withAlpha(30) : SGColors.tint(i.color, 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: dark ? i.color : SGColors.tint(i.color, 0.5)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(i.icon, size: 16, color: dark ? i.color : fg),
              if (!compact) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(i.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
                ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// Full-width banner with the mode and its explanation.
class ModeBanner extends StatelessWidget {
  const ModeBanner({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: services.pi,
      builder: (context, _) {
        final i = modeInfo(services.pi);
        return Material(
          color: SGColors.tint(i.color, 0.1),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Icon(i.icon, color: i.color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i.label, style: TextStyle(fontWeight: FontWeight.w700, color: i.color)),
                    Text(i.detail, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ]),
                ),
                if (onTap != null) const Icon(Icons.chevron_right, color: Colors.black38),
              ]),
            ),
          ),
        );
      },
    );
  }
}
