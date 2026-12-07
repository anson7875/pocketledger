import 'package:material_ui/material_ui.dart';

/// PocketLedger Bento design tokens and light/dark themes, aligned with
/// `src/pocketledger/templates/base.html`.
abstract final class BentoColors {
  static const Color lightScaffold = Color(0xFFF4F6FB);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFD1D9E6);
  static const Color lightTextPrimary = Color(0xFF131B2E);
  static const Color lightTextSecondary = Color(0xFF4B5563);
  static const Color lightEmerald = Color(0xFF065F46);
  static const Color lightEmeraldSoft = Color(0xFFD1FAE5);

  static const Color darkScaffold = Color(0xFF0B0F14);
  static const Color darkChrome = Color(0xFF0F141C);
  static const Color darkSurface = Color(0xFF131922);
  static const Color darkBorder = Color(0xFF1F2937);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkEmerald = Color(0xFF34D399);
  static const Color darkEmeraldDeep = Color(0xFF10B981);
}

abstract final class BentoTheme {
  static ThemeData light() {
    const colorScheme = ColorScheme.light(
      primary: BentoColors.lightEmerald,
      onPrimary: Colors.white,
      primaryContainer: BentoColors.lightEmeraldSoft,
      onPrimaryContainer: BentoColors.lightEmerald,
      secondary: BentoColors.lightEmerald,
      surface: BentoColors.lightSurface,
      onSurface: BentoColors.lightTextPrimary,
      onSurfaceVariant: BentoColors.lightTextSecondary,
      outline: BentoColors.lightBorder,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: BentoColors.lightScaffold,
      appBarTheme: const AppBarTheme(
        backgroundColor: BentoColors.lightSurface,
        foregroundColor: BentoColors.lightTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: BentoColors.lightSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: BentoColors.lightBorder.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }

  static ThemeData dark() {
    const colorScheme = ColorScheme.dark(
      primary: BentoColors.darkEmerald,
      onPrimary: BentoColors.darkScaffold,
      primaryContainer: Color(0xFF064E3B),
      onPrimaryContainer: BentoColors.darkEmerald,
      secondary: BentoColors.darkEmeraldDeep,
      surface: BentoColors.darkSurface,
      onSurface: BentoColors.darkTextPrimary,
      onSurfaceVariant: BentoColors.darkTextSecondary,
      outline: BentoColors.darkBorder,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: BentoColors.darkScaffold,
      appBarTheme: const AppBarTheme(
        backgroundColor: BentoColors.darkChrome,
        foregroundColor: BentoColors.darkTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: BentoColors.darkSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: BentoColors.darkBorder),
        ),
      ),
    );
  }
}
