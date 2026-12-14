import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/db/converters.dart';
import '../../domain/enums.dart';
import '../../domain/money.dart';
import '../../providers/app_providers.dart';
import '../../services/transactions_service.dart';
import '../theme/bento_theme.dart';
import '../theme/category_visuals.dart';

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

/// Compact Alipay-style inline eye toggle placed beside summary amounts.
class PrivacyEyeToggleButton extends ConsumerWidget {
  const PrivacyEyeToggleButton({
    super.key,
    this.color,
    this.size = 17,
  });

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final resolvedColor =
        color ?? Theme.of(context).colorScheme.onSurfaceVariant;

    return Tooltip(
      message: hideAmounts ? '顯示金額' : '隱藏金額',
      child: InkWell(
        onTap: () async {
          final next = !hideAmounts;
          ref.read(privacyHideAmountsProvider.notifier).state = next;
          await ref.read(settingsServiceProvider).setPrivacyHideAmounts(next);
        },
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            hideAmounts
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: size,
            color: resolvedColor,
          ),
        ),
      ),
    );
  }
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
    final String primaryTitle;
    final String amountPrefix;

    switch (tx.transactionType) {
      case TransactionType.income:
        accent = BentoColors.incomeColor(brightness);
        primaryTitle =
            tx.note.isNotEmpty ? tx.note : (tx.categoryName ?? '收入');
        amountPrefix = '+';
      case TransactionType.expense:
        accent = BentoColors.expenseColor(brightness);
        primaryTitle =
            tx.note.isNotEmpty ? tx.note : (tx.categoryName ?? '支出');
        amountPrefix = '-';
      case TransactionType.transfer:
        accent = BentoColors.transferColor(brightness);
        primaryTitle = tx.note.isNotEmpty
            ? tx.note
            : '${tx.accountName} → ${tx.toAccountName ?? ''}';
        amountPrefix = '';
    }

    final visual = categoryVisualForTransaction(
      tx.transactionType,
      tx.categoryName,
    );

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
            CategoryIconBadge(
              visual: visual,
              size: 38,
              iconSize: 20,
              borderRadius: 12,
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

/// Safe modal text-prompt dialog whose [TextEditingController] lives inside a
/// [StatefulWidget] so disposal happens only after the route finishes unmounting.
Future<({String action, String text})?> showTextPromptDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String? labelText,
  String? hintText,
  bool autofocus = true,
  TextInputType? keyboardType,
  int maxLines = 1,
  String confirmLabel = '儲存',
  String confirmAction = 'save',
  String? extraActionLabel,
  String? extraActionValue,
}) {
  return showDialog<({String action, String text})>(
    context: context,
    builder: (_) => _TextPromptDialog(
      title: title,
      initialValue: initialValue,
      labelText: labelText,
      hintText: hintText,
      autofocus: autofocus,
      keyboardType: keyboardType,
      maxLines: maxLines,
      confirmLabel: confirmLabel,
      confirmAction: confirmAction,
      extraActionLabel: extraActionLabel,
      extraActionValue: extraActionValue,
    ),
  );
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.initialValue,
    this.labelText,
    this.hintText,
    required this.autofocus,
    this.keyboardType,
    required this.maxLines,
    required this.confirmLabel,
    required this.confirmAction,
    this.extraActionLabel,
    this.extraActionValue,
  });

  final String title;
  final String initialValue;
  final String? labelText;
  final String? hintText;
  final bool autofocus;
  final TextInputType? keyboardType;
  final int maxLines;
  final String confirmLabel;
  final String confirmAction;
  final String? extraActionLabel;
  final String? extraActionValue;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: widget.autofocus,
        keyboardType: widget.keyboardType,
        maxLines: widget.maxLines,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
        ),
      ),
      actions: [
        if (widget.extraActionLabel != null && widget.extraActionValue != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop((
              action: widget.extraActionValue!,
              text: _controller.text,
            )),
            child: Text(widget.extraActionLabel!),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            action: widget.confirmAction,
            text: _controller.text,
          )),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
