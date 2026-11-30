import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'dashboard_screen.dart';
import 'exams_screen.dart';
import 'results_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'students_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const _titles = ['Dashboard', 'Students', 'Exams', 'Scan Sheet', 'Results', 'Settings'];

  @override
  void initState() {
    super.initState();
    services.hardware.addListener(_hw);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!services.settings.configured && mounted) {
        showSnack(context, 'Set the backend server IP in Settings first.', color: SGColors.review);
        setState(() => _index = 5);
      }
    });
  }

  void _hw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    services.hardware.removeListener(_hw);
    super.dispose();
  }

  void go(int i) => setState(() => _index = i);

  Widget _page() {
    switch (_index) {
      case 0:
        return DashboardScreen(onNavigate: go);
      case 1:
        return const StudentsScreen();
      case 2:
        return const ExamsScreen();
      case 3:
        return const ScanScreen();
      case 4:
        return const ResultsScreen();
      default:
        return const SettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hw = services.hardware;
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_index], style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          Tooltip(
            message: hw.connected
                ? (hw.devicesOnline > 0 ? 'Raspberry Pi online' : 'Server live link OK, no Pi connected')
                : 'Hardware link offline (manual capture still works)',
            child: Icon(
              hw.connected ? (hw.devicesOnline > 0 ? Icons.sensors : Icons.sensors_outlined) : Icons.sensors_off,
              color: hw.connected ? (hw.devicesOnline > 0 ? Colors.lightGreenAccent : Colors.white70) : Colors.white38,
            ),
          ),
          IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: () => go(5)),
        ],
      ),
      drawer: NavigationDrawer(
        selectedIndex: _index,
        onDestinationSelected: (i) {
          Navigator.pop(context);
          go(i);
        },
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 24, 16, 16),
            child: Row(children: [
              SGLogo(size: 44),
              SizedBox(width: 12),
              Text('SmartGrade', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SGColors.primary)),
            ]),
          ),
          for (final d in _destinations)
            NavigationDrawerDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
        ],
      ),
      body: SafeArea(child: _page()),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index > 4 ? 0 : _index,
        indicatorColor: SGColors.tint(SGColors.secondary, 0.35),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        onDestinationSelected: go,
        destinations: [
          for (final d in _destinations.take(5))
            NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
        ],
      ),
    );
  }

  static const _destinations = <(IconData, IconData, String)>[
    (Icons.dashboard_outlined, Icons.dashboard, 'Dashboard'),
    (Icons.people_outline, Icons.people, 'Students'),
    (Icons.assignment_outlined, Icons.assignment, 'Exams'),
    (Icons.document_scanner_outlined, Icons.document_scanner, 'Scan'),
    (Icons.insights_outlined, Icons.insights, 'Results'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
  ];
}
