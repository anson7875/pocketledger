import 'package:material_ui/material_ui.dart';

import '../../data/db/converters.dart';
import '../../domain/enums.dart';
import '../../domain/money.dart';
import '../../services/transactions_service.dart';
import '../theme/bento_theme.dart';

Color parseHexColor(String hex) {
  final cleaned = hex.replaceFirst('#', '').trim();
  if (cleaned.length == 6) {
    return Color(int.parse('FF$cleaned', radix: 16));
  }
  return BentoColors.lightEmerald;
}

void showAppSnackBar(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      backgroundColor: isError ? BentoColors.lightExpense : null,
    ),
  );
}

class MonthSwitcherCapsule extends StatelessWidget {
  const MonthSwitcherCapsule({
    super.key,
    required this.month,
    required this.onPrev,
    required this.onNext,
  });

  final String month;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: BentoColors.cardBorderColor(brightness)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: onPrev,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                '← 上月',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              month,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            TextButton(
              onPressed: onNext,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                '下月 →',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TransactionRowTile extends StatelessWidget {
  const TransactionRowTile({
    super.key,
    required this.tx,
    this.onTap,
    this.onDelete,
  });

  final TransactionView tx;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    final Color accent;
    final Color badgeBg;
    final IconData icon;
    final String primaryTitle;
    final String amountPrefix;

    switch (tx.transactionType) {
      case TransactionType.income:
        accent = BentoColors.incomeColor(brightness);
        badgeBg = brightness == Brightness.dark
            ? const Color(0xFF064E3B)
            : BentoColors.lightEmeraldSoft;
        icon = Icons.south_west_rounded;
        primaryTitle =
            tx.note.isNotEmpty ? tx.note : (tx.categoryName ?? '收入');
        amountPrefix = '+';
      case TransactionType.expense:
        accent = BentoColors.expenseColor(brightness);
        badgeBg = brightness == Brightness.dark
            ? BentoColors.darkExpenseSoft
            : BentoColors.lightExpenseSoft;
        icon = Icons.north_east_rounded;
        primaryTitle =
            tx.note.isNotEmpty ? tx.note : (tx.categoryName ?? '支出');
        amountPrefix = '-';
      case TransactionType.transfer:
        accent = BentoColors.transferColor(brightness);
        badgeBg = brightness == Brightness.dark
            ? BentoColors.darkTransferSoft
            : BentoColors.lightTransferSoft;
        icon = Icons.swap_horiz_rounded;
        primaryTitle = tx.note.isNotEmpty
            ? tx.note
            : '${tx.accountName} → ${tx.toAccountName ?? ''}';
        amountPrefix = '';
    }

    final subtitleParts = <String>[
      IsoDateTextConverter.formatIsoDate(tx.occurredOn),
      if (tx.transactionType == TransactionType.transfer)
        '${tx.accountName} → ${tx.toAccountName ?? ''}'
      else ...[
        if (tx.categoryName != null && tx.categoryName!.isNotEmpty)
          tx.categoryName!,
        tx.accountName,
      ],
    ];

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 18, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    primaryTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '$amountPrefix${formatMoney(tx.amount, currency: tx.currency)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (tx.toAmount != null && tx.toCurrency != null)
                  Text(
                    '→ ${formatMoney(tx.toAmount!, currency: tx.toCurrency!)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            if (onDelete != null) ...[
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                tooltip: '刪除交易',
                color: colorScheme.onSurfaceVariant,
                onPressed: onDelete,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
