import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/analytics.dart';
import '../../../domain/errors.dart';
import '../../../domain/money.dart';
import '../../../domain/overview.dart';
import '../../../providers/app_providers.dart';
import '../../theme/bento_theme.dart';
import '../../theme/category_visuals.dart';
import '../../widgets/bento_shared.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  int _tab = 0; // 0: 趨勢分析, 1: 年度報表

  @override
  Widget build(BuildContext context) {
    final content = RefreshIndicator(
      onRefresh: () async {
        await triggerFxRefresh(ref, force: false);
        bumpLedgerRevision(ref);
        await Future.wait([
          ref.read(monthlyOverviewProvider.future),
          ref.read(analyticsOverviewProvider.future),
        ]);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          widget.embedded ? 96 : 36,
        ),
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('收支與分類排行')),
              ButtonSegment(value: 1, label: Text('年度報表與匯出')),
            ],
            selected: {_tab},
            onSelectionChanged: (sel) => setState(() => _tab = sel.first),
          ),
          const SizedBox(height: 14),
          if (_tab == 0)
            const _TrendsTab()
          else
            const _AnnualReportTab(),
        ],
      ),
    );

    if (widget.embedded) {
      return content;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '財務分析與年度報表',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: content,
    );
  }
}

class _TrendsTab extends ConsumerWidget {
  const _TrendsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final months = ref.watch(analyticsMonthsProvider);
    final monthlyAsync = ref.watch(monthlyOverviewProvider);
    final overviewAsync = ref.watch(analyticsOverviewProvider);
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        monthlyAsync.when(
          data: (monthly) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MonthSwitcherCapsule(
                month: monthly.month,
                onPrev: () => ref.read(selectedMonthProvider.notifier).state =
                    monthly.prevMonth,
                onNext: () => ref.read(selectedMonthProvider.notifier).state =
                    monthly.nextMonth,
              ),
              const SizedBox(height: 12),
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
                            '分類支出排行',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '總支出 ${formatMoney(monthly.totalExpenses, currency: monthly.currency)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: colorScheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (monthly.categoryBreakdown.isEmpty)
                        Text(
                          '本月尚無支出紀錄。點擊下方「＋」開始第一筆記帳！',
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        )
                      else
                        for (final item in monthly.categoryBreakdown) ...[
                          _AnalyticsCategoryBreakdownRow(
                            item: item,
                            currency: monthly.currency,
                          ),
                          const SizedBox(height: 10),
                        ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
          loading: () => const SizedBox.shrink(),
          error: (err, _) => Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('載入分類支出排行失敗：$err'),
            ),
          ),
        ),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 6, label: Text('最近 6 個月')),
            ButtonSegment(value: 12, label: Text('最近 12 個月')),
          ],
          selected: {months},
          onSelectionChanged: (sel) =>
              ref.read(analyticsMonthsProvider.notifier).state = sel.first,
        ),
        const SizedBox(height: 12),
        overviewAsync.when(
          data: (overview) {
            final nw = overview.netWorth;
            final comp = overview.monthlyComparison;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Net Worth Trend Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '淨資產走勢',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(width: 4),
                                PrivacyEyeToggleButton(),
                              ],
                            ),
                            if (nw.changePercentage != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${nw.changeAmount >= zeroMoney ? '+' : ''}${nw.changePercentage!.toStringAsFixed(1)}%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: colorScheme.primary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatDisplayMoney(
                            nw.currentNetWorth,
                            currency: nw.currency,
                            hideAmounts: hideAmounts,
                          ),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '總資產 ${formatDisplayMoney(nw.currentAssets, currency: nw.currency, hideAmounts: hideAmounts)} · 負債 ${formatDisplayMoney(nw.currentLiabilities, currency: nw.currency, hideAmounts: hideAmounts)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 140,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _NetWorthLinePainter(
                              points: nw.points,
                              lineColor: colorScheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final pt in nw.points)
                              Text(
                                pt.label,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Monthly Comparison Bar Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '各月收入與支出對比',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '月均支出 ${formatMoney(comp.averageMonthlyExpense, currency: comp.currency)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 130,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final pt in comp.points)
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Container(
                                              width: 8,
                                              height:
                                                  (pt.incomeBarHeight.toDouble() /
                                                          100.0) *
                                                      100.0,
                                              decoration: BoxDecoration(
                                                color: BentoColors.incomeColor(
                                                  brightness,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            Container(
                                              width: 8,
                                              height:
                                                  (pt.expenseBarHeight.toDouble() /
                                                          100.0) *
                                                      100.0,
                                              decoration: BoxDecoration(
                                                color: BentoColors.expenseColor(
                                                  brightness,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        pt.label,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Currency Breakdown Card
                if (nw.currencyBreakdown.isNotEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '各幣別資產分佈',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final item in nw.currencyBreakdown)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${item.currency}（${item.accountCount} 個帳戶）',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                '原幣：${formatMoney(item.nativeBalance, currency: item.currency)}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Text(
                                formatMoney(
                                  item.baseBalance,
                                  currency: nw.currency,
                                ),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (err, _) => Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('載入趨勢分析失敗：$err'),
            ),
          ),
        ),
      ],
    );
  }
}

class _NetWorthLinePainter extends CustomPainter {
  const _NetWorthLinePainter({
    required this.points,
    required this.lineColor,
  });

  final List<NetWorthPoint> points;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) {
      return;
    }
    const viewW = 320.0;
    const viewH = 130.0;

    final path = Path();
    final areaPath = Path();
    for (var i = 0; i < points.length; i++) {
      final px = (points[i].svgX.toDouble() / viewW) * size.width;
      final py = (points[i].svgY.toDouble() / viewH) * size.height;
      if (i == 0) {
        path.moveTo(px, py);
        areaPath.moveTo(px, (116.0 / viewH) * size.height);
        areaPath.lineTo(px, py);
      } else {
        path.lineTo(px, py);
        areaPath.lineTo(px, py);
      }
      if (i == points.length - 1) {
        areaPath.lineTo(px, (116.0 / viewH) * size.height);
        areaPath.close();
      }
    }

    final fillPaint = Paint()
      ..color = lineColor.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;
    canvas.drawPath(areaPath, fillPaint);

    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, strokePaint);

    final dotPaint = Paint()..color = lineColor;
    for (final pt in points) {
      final px = (pt.svgX.toDouble() / viewW) * size.width;
      final py = (pt.svgY.toDouble() / viewH) * size.height;
      canvas.drawCircle(Offset(px, py), 3.2, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _NetWorthLinePainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.lineColor != lineColor;
  }
}

class _AnnualReportTab extends ConsumerWidget {
  const _AnnualReportTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(selectedAnnualYearProvider);
    final summaryAsync = ref.watch(annualSummaryProvider);
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: () => ref
                      .read(selectedAnnualYearProvider.notifier)
                      .state = year - 1,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  '$year 年財務摘要',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                IconButton(
                  onPressed: () => ref
                      .read(selectedAnnualYearProvider.notifier)
                      .state = year + 1,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        summaryAsync.when(
          data: (summary) {
            final savingsStr = summary.savingsRate != null
                ? '${summary.savingsRate!.toStringAsFixed(1)}%'
                : '--';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '全年淨儲蓄',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const PrivacyEyeToggleButton(),
                              ],
                            ),
                            Text(
                              '儲蓄率 $savingsStr',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatDisplayMoney(
                            summary.netSavings,
                            currency: summary.currency,
                            hideAmounts: hideAmounts,
                          ),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '總收入：${formatDisplayMoney(summary.totalIncome, currency: summary.currency, hideAmounts: hideAmounts)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: BentoColors.incomeColor(brightness),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                '總支出：${formatDisplayMoney(summary.totalExpenses, currency: summary.currency, hideAmounts: hideAmounts)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: BentoColors.expenseColor(brightness),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () async {
                                  await _exportAnnualCsv(context, ref, summary);
                                },
                                icon: const Icon(
                                  Icons.table_chart_outlined,
                                  size: 16,
                                ),
                                label: const Text('匯出年度 CSV'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  await _exportAnnualJson(
                                    context,
                                    ref,
                                    summary,
                                  );
                                },
                                icon: const Icon(
                                  Icons.data_object_rounded,
                                  size: 16,
                                ),
                                label: const Text('匯出年度 JSON'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '年度分類支出',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (summary.categoryBreakdown.isEmpty)
                          const Text('該年度尚無支出分類紀錄。')
                        else
                          for (final item in summary.categoryBreakdown)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CategoryIconBadge(
                                visual: categoryVisualForName(
                                  item.categoryName,
                                  isIncome: false,
                                ),
                                size: 34,
                                iconSize: 17,
                                borderRadius: 10,
                              ),
                              title: Text(
                                item.categoryName,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              trailing: Text(
                                '${formatMoney(item.total, currency: summary.currency)} (${item.percentage.toStringAsFixed(1)}%)',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (err, _) => Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('載入年度報表失敗：$err'),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _exportAnnualCsv(
    BuildContext context,
    WidgetRef ref,
    AnnualSummary summary,
  ) async {
    try {
      final csv = renderAnnualSummaryCsv(summary);
      final saved = await ref.read(localPlatformActionsProvider).saveTextFile(
            filename: 'pocketledger_annual_${summary.year}.csv',
            mimeType: 'text/csv',
            content: csv,
          );
      if (context.mounted && saved) {
        showAppSnackBar(context, '已匯出 ${summary.year} 年度 CSV 報表');
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }

  Future<void> _exportAnnualJson(
    BuildContext context,
    WidgetRef ref,
    AnnualSummary summary,
  ) async {
    try {
      final payload = {
        'year': summary.year,
        'currency': summary.currency,
        'total_income': formatMoneyString(summary.totalIncome),
        'total_expenses': formatMoneyString(summary.totalExpenses),
        'net_savings': formatMoneyString(summary.netSavings),
        'savings_rate': summary.savingsRate?.toStringAsFixed(1),
        'monthly_points': [
          for (final pt in summary.monthlyPoints)
            {
              'month': pt.month,
              'income': formatMoneyString(pt.income),
              'expenses': formatMoneyString(pt.expenses),
              'net_cash_flow': formatMoneyString(pt.netCashFlow),
            },
        ],
        'category_breakdown': [
          for (final cat in summary.categoryBreakdown)
            {
              'category_id': cat.categoryId,
              'category_name': cat.categoryName,
              'total': formatMoneyString(cat.total),
              'percentage': cat.percentage.toStringAsFixed(1),
            },
        ],
      };
      final jsonStr =
          '${const JsonEncoder.withIndent('  ').convert(payload)}\n';
      final saved = await ref.read(localPlatformActionsProvider).saveTextFile(
            filename: 'pocketledger_annual_${summary.year}.json',
            mimeType: 'application/json',
            content: jsonStr,
          );
      if (context.mounted && saved) {
        showAppSnackBar(context, '已匯出 ${summary.year} 年度 JSON 報表');
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }
}

class _AnalyticsCategoryBreakdownRow extends StatelessWidget {
  const _AnalyticsCategoryBreakdownRow({
    required this.item,
    required this.currency,
  });

  final CategoryBreakdownItem item;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final visual = categoryVisualForName(item.categoryName, isIncome: false);
    final barColor = visual.fg(brightness);
    final pctFactor = (item.percentage.toDouble() / 100.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  CategoryIconBadge(
                    visual: visual,
                    size: 32,
                    iconSize: 16,
                    borderRadius: 10,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      item.categoryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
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
