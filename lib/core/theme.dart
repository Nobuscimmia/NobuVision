import 'package:flutter/material.dart';

/// Identità visiva NobuVision: dark profondo + oro Nobu.
class NobuTheme {
  static const gold = Color(0xFFE8B84B);
  static const goldDark = Color(0xFFC9922F);
  static const bg = Color(0xFF0A0C12);
  static const surface = Color(0xFF13161F);
  static const surfaceHigh = Color(0xFF1B1F2C);
  static const textDim = Color(0xFF8A90A3);

  static const goldGradient = LinearGradient(
    colors: [gold, goldDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// [tv] = modalità 10-foot: comandi più grandi e anello di focus SEMPRE
  /// visibile (sulla TV si naviga col telecomando, non col mouse: se non si
  /// vede cosa è selezionato non si capisce dove si è).
  static ThemeData dark({bool tv = false}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: gold,
      brightness: Brightness.dark,
      primary: gold,
      onPrimary: const Color(0xFF1A1405),
      surface: surface,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(gold),
          foregroundColor: const WidgetStatePropertyAll(Color(0xFF1A1405)),
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(
              horizontal: tv ? 34 : 24, vertical: tv ? 22 : 16)),
          textStyle: WidgetStatePropertyAll(TextStyle(
              fontWeight: FontWeight.w700, fontSize: tv ? 18 : 15)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14))),
          // bordo bianco quando ha il focus da telecomando/tastiera
          side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused)
              ? const BorderSide(color: Colors.white, width: 3)
              : null),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(
              horizontal: tv ? 30 : 22, vertical: tv ? 22 : 16)),
          textStyle: WidgetStatePropertyAll(TextStyle(fontSize: tv ? 17 : 14)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14))),
          side: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.focused)
                  ? const BorderSide(color: gold, width: 3)
                  : BorderSide(color: Colors.white.withValues(alpha: 0.25))),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        hintStyle: const TextStyle(color: textDim),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: gold, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: gold.withValues(alpha: 0.18),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? gold : textDim,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected) ? gold : textDim,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: const TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}
