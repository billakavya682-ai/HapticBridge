import 'package:flutter/material.dart';

// Original HapticBridge colours (unchanged).
const purple = Color(0xFF8B5CF6);
const background = Color(0xFF100B1C);
const surface = Color(0xFF1D1530);

// Supporting colours.
const surfaceHigh = Color(0xFF2A1F45);
const purpleLight = Color(0xFFC4B5FD);
const successColor = Color(0xFF34D399);
const errorColor = Color(0xFFF87171);
const warningColor = Color(0xFFFBBF24);
const mutedText = Colors.white60;

ThemeData buildHapticTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: purple,
    brightness: Brightness.dark,
  ).copyWith(primary: purple, surface: background);

  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: scheme,
    useMaterial3: true,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: surface,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: purple,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: purple.withValues(alpha: 0.35),
      side: BorderSide(color: purple.withValues(alpha: 0.35)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(color: Colors.white.withValues(alpha: 0.08)),
  );
}
