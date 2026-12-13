import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../domain/enums.dart';

/// Visual styling pair (Phosphor Duotone icon + Tailwind Light/Dark pastel
/// surface & foreground tokens) for a PocketLedger category or transfer.
@immutable
class CategoryVisual {
  const CategoryVisual({
    required this.icon,
    required this.lightBg,
    required this.lightFg,
    required this.darkBg,
    required this.darkFg,
  });

  final PhosphorDuotoneIconData icon;
  final Color lightBg;
  final Color lightFg;
  final Color darkBg;
  final Color darkFg;

  Color bg(Brightness brightness) =>
      brightness == Brightness.dark ? darkBg : lightBg;

  Color fg(Brightness brightness) =>
      brightness == Brightness.dark ? darkFg : lightFg;
}

const CategoryVisual _transferVisual = CategoryVisual(
  icon: PhosphorIconsDuotone.arrowsLeftRight,
  lightBg: Color(0xFFE0F2FE),
  lightFg: Color(0xFF0284C7),
  darkBg: Color(0xFF0C4A6E),
  darkFg: Color(0xFF38BDF8),
);

const Map<String, CategoryVisual> _expenseCategoryVisuals = {
  '餐飲': CategoryVisual(
    icon: PhosphorIconsDuotone.forkKnife,
    lightBg: Color(0xFFFFEDD5),
    lightFg: Color(0xFFEA580C),
    darkBg: Color(0xFF431407),
    darkFg: Color(0xFFFB923C),
  ),
  '交通': CategoryVisual(
    icon: PhosphorIconsDuotone.train,
    lightBg: Color(0xFFE0F2FE),
    lightFg: Color(0xFF0284C7),
    darkBg: Color(0xFF082F49),
    darkFg: Color(0xFF38BDF8),
  ),
  '購物': CategoryVisual(
    icon: PhosphorIconsDuotone.shoppingBag,
    lightBg: Color(0xFFFFE4E6),
    lightFg: Color(0xFFE11D48),
    darkBg: Color(0xFF4C0519),
    darkFg: Color(0xFFFB7185),
  ),
  '日用': CategoryVisual(
    icon: PhosphorIconsDuotone.basket,
    lightBg: Color(0xFFCCFBF1),
    lightFg: Color(0xFF0D9488),
    darkBg: Color(0xFF042F2E),
    darkFg: Color(0xFF2DD4BF),
  ),
  '娛樂': CategoryVisual(
    icon: PhosphorIconsDuotone.gameController,
    lightBg: Color(0xFFEDE9FE),
    lightFg: Color(0xFF7C3AED),
    darkBg: Color(0xFF2E1065),
    darkFg: Color(0xFFA78BFA),
  ),
  '居家': CategoryVisual(
    icon: PhosphorIconsDuotone.house,
    lightBg: Color(0xFFE0E7FF),
    lightFg: Color(0xFF4F46E5),
    darkBg: Color(0xFF1E1B4B),
    darkFg: Color(0xFF818CF8),
  ),
  '醫療': CategoryVisual(
    icon: PhosphorIconsDuotone.firstAidKit,
    lightBg: Color(0xFFD1FAE5),
    lightFg: Color(0xFF059669),
    darkBg: Color(0xFF022C22),
    darkFg: Color(0xFF34D399),
  ),
  '其他': CategoryVisual(
    icon: PhosphorIconsDuotone.squaresFour,
    lightBg: Color(0xFFF1F5F9),
    lightFg: Color(0xFF475569),
    darkBg: Color(0xFF1E293B),
    darkFg: Color(0xFF94A3B8),
  ),
};

const Map<String, CategoryVisual> _incomeCategoryVisuals = {
  '薪資': CategoryVisual(
    icon: PhosphorIconsDuotone.money,
    lightBg: Color(0xFFD1FAE5),
    lightFg: Color(0xFF059669),
    darkBg: Color(0xFF022C22),
    darkFg: Color(0xFF34D399),
  ),
  '獎金': CategoryVisual(
    icon: PhosphorIconsDuotone.gift,
    lightBg: Color(0xFFFEF3C7),
    lightFg: Color(0xFFD97706),
    darkBg: Color(0xFF451A03),
    darkFg: Color(0xFFFBBF24),
  ),
  '兼職': CategoryVisual(
    icon: PhosphorIconsDuotone.laptop,
    lightBg: Color(0xFFCFFAFE),
    lightFg: Color(0xFF0891B2),
    darkBg: Color(0xFF083344),
    darkFg: Color(0xFF22D3EE),
  ),
  '利息': CategoryVisual(
    icon: PhosphorIconsDuotone.trendUp,
    lightBg: Color(0xFFECFCCB),
    lightFg: Color(0xFF65A30D),
    darkBg: Color(0xFF1A2E05),
    darkFg: Color(0xFFA3E635),
  ),
  '其他': CategoryVisual(
    icon: PhosphorIconsDuotone.dotsThreeCircle,
    lightBg: Color(0xFFF1F5F9),
    lightFg: Color(0xFF475569),
    darkBg: Color(0xFF1E293B),
    darkFg: Color(0xFF94A3B8),
  ),
};

const List<({Color lightBg, Color lightFg, Color darkBg, Color darkFg})>
    _fallbackPalette = [
  (
    lightBg: Color(0xFFFFEDD5),
    lightFg: Color(0xFFEA580C),
    darkBg: Color(0xFF431407),
    darkFg: Color(0xFFFB923C),
  ),
  (
    lightBg: Color(0xFFE0F2FE),
    lightFg: Color(0xFF0284C7),
    darkBg: Color(0xFF082F49),
    darkFg: Color(0xFF38BDF8),
  ),
  (
    lightBg: Color(0xFFFFE4E6),
    lightFg: Color(0xFFE11D48),
    darkBg: Color(0xFF4C0519),
    darkFg: Color(0xFFFB7185),
  ),
  (
    lightBg: Color(0xFFCCFBF1),
    lightFg: Color(0xFF0D9488),
    darkBg: Color(0xFF042F2E),
    darkFg: Color(0xFF2DD4BF),
  ),
  (
    lightBg: Color(0xFFEDE9FE),
    lightFg: Color(0xFF7C3AED),
    darkBg: Color(0xFF2E1065),
    darkFg: Color(0xFFA78BFA),
  ),
  (
    lightBg: Color(0xFFE0E7FF),
    lightFg: Color(0xFF4F46E5),
    darkBg: Color(0xFF1E1B4B),
    darkFg: Color(0xFF818CF8),
  ),
  (
    lightBg: Color(0xFFFEF3C7),
    lightFg: Color(0xFFD97706),
    darkBg: Color(0xFF451A03),
    darkFg: Color(0xFFFBBF24),
  ),
  (
    lightBg: Color(0xFFCFFAFE),
    lightFg: Color(0xFF0891B2),
    darkBg: Color(0xFF083344),
    darkFg: Color(0xFF22D3EE),
  ),
];

/// Returns the semantic [CategoryVisual] for a category [name].
///
/// Custom user-created categories receive a deterministic hue from
/// [_fallbackPalette] paired with a Duotone tag/coins icon.
CategoryVisual categoryVisualForName(
  String? name, {
  required bool isIncome,
}) {
  final trimmed = name?.trim() ?? '';
  if (trimmed.isNotEmpty) {
    final table = isIncome ? _incomeCategoryVisuals : _expenseCategoryVisuals;
    final exact = table[trimmed];
    if (exact != null) {
      return exact;
    }
    final hash = trimmed.codeUnits.fold<int>(0, (acc, unit) => acc + unit);
    final swatch = _fallbackPalette[hash % _fallbackPalette.length];
    return CategoryVisual(
      icon: isIncome ? PhosphorIconsDuotone.coins : PhosphorIconsDuotone.tag,
      lightBg: swatch.lightBg,
      lightFg: swatch.lightFg,
      darkBg: swatch.darkBg,
      darkFg: swatch.darkFg,
    );
  }
  return isIncome
      ? _incomeCategoryVisuals['其他']!
      : _expenseCategoryVisuals['其他']!;
}

/// Returns the semantic [CategoryVisual] for any ledger transaction.
CategoryVisual categoryVisualForTransaction(
  TransactionType type,
  String? categoryName,
) {
  switch (type) {
    case TransactionType.transfer:
      return _transferVisual;
    case TransactionType.income:
      return categoryVisualForName(categoryName, isIncome: true);
    case TransactionType.expense:
      return categoryVisualForName(categoryName, isIncome: false);
  }
}

/// Soft pastel rounded container rendering a Phosphor Duotone category icon.
class CategoryIconBadge extends StatelessWidget {
  const CategoryIconBadge({
    super.key,
    required this.visual,
    this.size = 44,
    this.iconSize = 22,
    this.borderRadius = 14,
  });

  final CategoryVisual visual;
  final double size;
  final double iconSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: visual.bg(brightness),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: PhosphorIcon(
        visual.icon,
        size: iconSize,
        color: visual.fg(brightness),
        duotoneSecondaryOpacity: 0.24,
      ),
    );
  }
}
