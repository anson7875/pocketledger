import 'package:material_ui/material_ui.dart';

/// PocketLedger Bento design tokens and light/dark themes, aligned with
/// `src/pocketledger/templates/base.html`.
abstract final class BentoColors {
  static const Color lightOuterBg = Color(0xFFEEF2F9);
  static const Color lightScaffold = Color(0xFFF4F6FB);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFD1D9E6);
  static const Color lightTextPrimary = Color(0xFF131B2E);
  static const Color lightTextSecondary = Color(0xFF4B5563);
  static const Color lightEmerald = Color(0xFF065F46);
  static const Color lightEmeraldSoft = Color(0xFFD1FAE5);
  static const Color lightIncome = Color(0xFF059669);
  static const Color lightExpense = Color(0xFFE11D48);
  static const Color lightExpenseSoft = Color(0xFFFFE4E6);
  static const Color lightTransfer = Color(0xFF0284C7);
  static const Color lightTransferSoft = Color(0xFFE0F2FE);

  static const Color darkOuterBg = Color(0xFF06090D);
  static const Color darkScaffold = Color(0xFF0B0F14);
  static const Color darkChrome = Color(0xFF0F141C);
  static const Color darkSurface = Color(0xFF131922);
  static const Color darkSurfaceElevated = Color(0xFF1C2430);
  static const Color darkBorder = Color(0xFF1F2937);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkEmerald = Color(0xFF34D399);
  static const Color darkEmeraldDeep = Color(0xFF10B981);
  static const Color darkIncome = Color(0xFF34D399);
  static const Color darkExpense = Color(0xFFFB7185);
  static const Color darkExpenseSoft = Color(0xFF4C0519);
  static const Color darkTransfer = Color(0xFF38BDF8);
  static const Color darkTransferSoft = Color(0xFF0C4A6E);

  static const List<Color> heroGradientLight = [
    Color(0xFF1E1B4B),
    Color(0xFF13384A),
    Color(0xFF065F46),
  ];

  static const List<Color> heroGradientDark = [
    Color(0xFF0F172A),
    Color(0xFF0D2829),
    Color(0xFF064E3B),
  ];

  static Color incomeColor(Brightness brightness) =>
      brightness == Brightness.dark ? darkIncome : lightIncome;

  static Color expenseColor(Brightness brightness) =>
      brightness == Brightness.dark ? darkExpense : lightExpense;

  static Color transferColor(Brightness brightness) =>
      brightness == Brightness.dark ? darkTransfer : lightTransfer;

  static Color cardBorderColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? darkBorder
          : lightBorder.withValues(alpha: 0.7);
}

abstract final class BentoTheme {
  static ThemeData light() {
    const colorScheme = ColorScheme.light(
      primary: BentoColors.lightEmerald,
      onPrimary: Colors.white,
      primaryContainer: BentoColors.lightEmeraldSoft,
      onPrimaryContainer: BentoColors.lightEmerald,
      secondary: BentoColors.lightEmerald,
      error: BentoColors.lightExpense,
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
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: BentoColors.lightBorder.withValues(alpha: 0.7),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BentoColors.lightScaffold,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: BentoColors.lightBorder.withValues(alpha: 0.8),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: BentoColors.lightBorder.withValues(alpha: 0.8),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: BentoColors.lightEmerald,
            width: 1.5,
          ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
      error: BentoColors.darkExpense,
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
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: BentoColors.darkBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BentoColors.darkChrome,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: BentoColors.darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: BentoColors.darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: BentoColors.darkEmerald,
            width: 1.5,
          ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }
}
