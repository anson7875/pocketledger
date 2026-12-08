import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/money.dart';
import '../../../domain/overview.dart';
import '../../../providers/app_providers.dart';
import '../../../services/overview_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';
import '../quick_entry/quick_entry_sheet.dart';
import '../receipts/receipt_scan_screen.dart';

class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overviewAsync = ref.watch(monthlyOverviewProvider);

    return RefreshIndicator(
      onRefresh: () async {
        await triggerFxRefresh(ref, force: false);
        bumpLedgerRevision(ref);
        await ref.read(monthlyOverviewProvider.future);
      },
      child: overviewAsync.when(
        data: (overview) => _OverviewBody(overview: overview),
        loading: () => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: const [
            SizedBox(height: 120),
            Center(child: CircularProgressIndicator()),
          ],
        ),
        error: (err, _) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('載入總覽失敗：$err'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverviewBody extends ConsumerWidget {
  const _OverviewBody({required this.overview});

  final MonthlyOverviewView overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final isNegativeFlow = overview.netCashFlow < zeroMoney;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        MonthSwitcherCapsule(
          month: overview.month,
          onPrev: () =>
              ref.read(selectedMonthProvider.notifier).state = overview.prevMonth,
          onNext: () =>
              ref.read(selectedMonthProvider.notifier).state = overview.nextMonth,
        ),
        const SizedBox(height: 14),
        // Total Balance Gradient Hero Card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: brightness == Brightness.dark
                  ? BentoColors.heroGradientDark
                  : BentoColors.heroGradientLight,
            ),
            border: brightness == Brightness.dark
                ? Border.all(
                    color: BentoColors.darkEmeraldDeep.withValues(alpha: 0.25),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '帳戶總餘額',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'M1 本地離線模式',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                formatMoney(
                  overview.totalAccountBalance,
                  currency: overview.currency,
                ),
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: overview.totalAccountBalance < zeroMoney
                      ? const Color(0xFFFECDD3)
                      : Colors.white,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 2-Column Bento Cash Flow Grid
        Row(
          children: [
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '本月收入',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Icon(
                            Icons.trending_up_rounded,
                            size: 18,
                            color: BentoColors.incomeColor(brightness),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        formatMoney(
                          overview.totalIncome,
                          currency: overview.currency,
                        ),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: BentoColors.incomeColor(brightness),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '本月支出',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Icon(
                            Icons.trending_down_rounded,
                            size: 18,
                            color: BentoColors.expenseColor(brightness),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        formatMoney(
                          overview.totalExpenses,
                          currency: overview.currency,
                        ),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: BentoColors.expenseColor(brightness),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Net Cash Flow Highlight Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: isNegativeFlow
                ? (brightness == Brightness.dark
                    ? const Color(0xFF2D1219)
                    : const Color(0xFFFFF1F2))
                : (brightness == Brightness.dark
                    ? const Color(0xFF0A241E)
                    : const Color(0xFFECFDF5)),
            border: Border.all(
              color: isNegativeFlow
                  ? BentoColors.expenseColor(brightness).withValues(alpha: 0.35)
                  : BentoColors.incomeColor(brightness).withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本月淨收支',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isNegativeFlow
                          ? BentoColors.expenseColor(brightness)
                          : BentoColors.incomeColor(brightness),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatMoney(
                      overview.netCashFlow,
                      currency: overview.currency,
                    ),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isNegativeFlow ? '入不敷出' : '結餘正向',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isNegativeFlow
                        ? BentoColors.expenseColor(brightness)
                        : BentoColors.incomeColor(brightness),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Quick Action Strip
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: () => showQuickEntrySheet(context),
                icon: const Icon(Icons.bolt_rounded, size: 18),
                label: const Text('快捷記帳'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ReceiptScanScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.document_scanner_outlined, size: 18),
                label: const Text('掃描收據'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Category Spending Breakdown Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '分類支出排行',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                if (overview.categoryBreakdown.isEmpty)
                  Text(
                    '本月尚無支出紀錄。點擊下方「＋」開始第一筆記帳！',
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final item in overview.categoryBreakdown) ...[
                    _CategoryBreakdownRow(
                      item: item,
                      currency: overview.currency,
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Recent Transactions Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '近期交易',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(activeTabProvider.notifier).state = 1,
                      child: const Text('查看全部 →'),
                    ),
                  ],
                ),
                if (overview.recentTransactions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '本月尚無交易紀錄。',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final tx in overview.recentTransactions)
                    TransactionRowTile(
                      tx: tx,
                      onTap: () =>
                          showQuickEntrySheet(context, initialTransaction: tx),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryBreakdownRow extends StatelessWidget {
  const _CategoryBreakdownRow({
    required this.item,
    required this.currency,
  });

  final CategoryBreakdownItem item;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final barColor = parseHexColor(item.color);
    final pctFactor =
        (item.percentage.toDouble() / 100.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: barColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  item.categoryName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Text(
              '${formatMoney(item.total, currency: currency)} (${item.percentage.toStringAsFixed(1)}%)',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: pctFactor,
            minHeight: 7,
            color: barColor,
            backgroundColor: barColor.withValues(alpha: 0.14),
          ),
        ),
      ],
    );
  }
}
