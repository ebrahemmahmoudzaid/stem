import 'package:flutter/material.dart';

import '../papers/screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mode_indicator.dart';
import 'dashboard_screen.dart';
import 'history_screen.dart';
import 'mcq_review_screen.dart';
import 'pi_settings_screen.dart';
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

  // 0-4 are in the bottom bar; 5-6 in the drawer. Raspberry Pi opens its own page.
  static const _titles = [
    'Dashboard',
    'Students',
    'Exams',
    'Scan Page',
    'History',
    'MCQ Review',
    'Settings',
  ];

  void go(int i) => setState(() => _index = i);

  void _openPi() =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => const PiSettingsScreen()));

  Widget _page() {
    switch (_index) {
      case 0:
        return DashboardScreen(onNavigate: go);
      case 1:
        return const StudentsScreen();
      case 2:
        return const PapersScreen(embedded: true);
      case 3:
        return const ScanScreen();
      case 4:
        return const HistoryScreen();
      case 5:
        return const McqReviewScreen();
      default:
        return const SettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_index], style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Center(
              child: ModeIndicator(
                compact: MediaQuery.of(context).size.width < 600,
                dark: true,
                onTap: _openPi,
              ),
            ),
          ),
          IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: () => go(6)),
        ],
      ),
      drawer: NavigationDrawer(
        selectedIndex: _index,
        onDestinationSelected: (i) {
          Navigator.pop(context);
          if (i == _drawer.length - 1) {
            _openPi();
          } else {
            go(i);
          }
        },
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 24, 16, 8),
            child: Row(children: [
              SGLogo(size: 44),
              SizedBox(width: 12),
              Text(
                'SmartGrade',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SGColors.primary),
              ),
            ]),
          ),
          const Padding(padding: EdgeInsets.fromLTRB(24, 0, 24, 12), child: ModeIndicator()),
          for (final d in _drawer)
            NavigationDrawerDestination(
              icon: Icon(d.$1),
              selectedIcon: Icon(d.$2),
              label: Text(d.$3),
            ),
        ],
      ),
      body: SafeArea(child: _page()),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index > 4 ? 0 : _index,
        indicatorColor: SGColors.tint(SGColors.secondary, 0.35),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        onDestinationSelected: go,
        destinations: [
          for (final d in _drawer.take(5))
            NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
        ],
      ),
    );
  }

  static const _drawer = <(IconData, IconData, String)>[
    (Icons.dashboard_outlined, Icons.dashboard, 'Dashboard'),
    (Icons.people_outline, Icons.people, 'Students'),
    (Icons.assignment_outlined, Icons.assignment, 'Exams'),
    (Icons.document_scanner_outlined, Icons.document_scanner, 'Scan'),
    (Icons.history_outlined, Icons.history, 'History'),
    (Icons.rate_review_outlined, Icons.rate_review, 'MCQ Review'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
    (Icons.router_outlined, Icons.router, 'Raspberry Pi'),
  ];
}
