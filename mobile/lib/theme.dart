import 'package:flutter/material.dart';

class SGColors {
  static const primary = Color(0xFF0D2A5C); // dark blue
  static const secondary = Color(0xFF4FA3E0); // light blue
  static const background = Color(0xFFF5F7FB);
  static const correct = Color(0xFF2E9E5B);
  static const wrong = Color(0xFFD64545);
  static const unanswered = Color(0xFF8A94A6);
  static const review = Color(0xFFE5A100);

  static Color tint(Color c, double opacity) => c.withAlpha((opacity * 255).round());

  static Color forStatus(String s) {
    switch (s) {
      case 'correct':
        return correct;
      case 'wrong':
        return wrong;
      case 'needs_review':
        return review;
      default:
        return unanswered;
    }
  }

  static String labelForStatus(String s) {
    switch (s) {
      case 'correct':
        return 'Correct';
      case 'wrong':
        return 'Wrong';
      case 'needs_review':
        return 'Needs Review';
      default:
        return 'Unanswered';
    }
  }

  static IconData iconForStatus(String s) {
    switch (s) {
      case 'correct':
        return Icons.check_circle;
      case 'wrong':
        return Icons.cancel;
      case 'needs_review':
        return Icons.help;
      default:
        return Icons.remove_circle_outline;
    }
  }

  static Color forPercentage(double p) {
    if (p >= 80) return correct;
    if (p >= 50) return review;
    return wrong;
  }
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: SGColors.primary,
    primary: SGColors.primary,
    secondary: SGColors.secondary,
    surface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: SGColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: SGColors.primary,
      foregroundColor: Colors.white,
      centerTitle: false,
      elevation: 0,
    ),
    visualDensity: VisualDensity.standard,
  );
}

InputDecoration sgInput(String label, {IconData? icon, String? hint, String? helper}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    prefixIcon: icon == null ? null : Icon(icon),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
  );
}
