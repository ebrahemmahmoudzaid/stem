import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_shell.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  String? _initError;
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..forward();

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final started = DateTime.now();
    try {
      await services.init(); // local SQLite + settings; Raspberry Pi link starts in background
    } catch (e) {
      if (!mounted) return;
      setState(() => _initError = e.toString());
      return;
    }
    final wait = const Duration(milliseconds: 1600) - DateTime.now().difference(started);
    if (wait > Duration.zero) await Future.delayed(wait);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const HomeShell()));
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SGColors.primary,
      body: Center(
        child: FadeTransition(
          opacity: _anim,
          child: ScaleTransition(
            scale: Tween(begin: 0.85, end: 1.0).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutBack)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SGLogo(size: 110),
              const SizedBox(height: 24),
              const Text('SmartGrade',
                  style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
              const SizedBox(height: 8),
              const Text('Smart Examination. Accurate Results.',
                  style: TextStyle(color: SGColors.secondary, fontSize: 15, fontStyle: FontStyle.italic)),
              const SizedBox(height: 40),
              if (_initError == null)
                const SizedBox(
                  width: 140,
                  child:
                      LinearProgressIndicator(color: SGColors.secondary, backgroundColor: Colors.white24, minHeight: 4),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text('Could not open local database:\n$_initError',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
