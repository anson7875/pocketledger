import 'package:decimal/decimal.dart';

import 'errors.dart';
import 'money.dart';
import 'overview.dart';

const List<int> allowedAnalyticsMonths = [6, 12];
final Decimal _hundred = Decimal.fromInt(100);
final Decimal _svgXLeft = Decimal.fromInt(16);
final Decimal _svgXRight = Decimal.fromInt(304);
final Decimal _svgYTop = Decimal.fromInt(14);
final Decimal _svgYBottom = Decimal.fromInt(116);
final Decimal _svgYMid = Decimal.parse('65.0');
final Decimal _minVisibleBarPct = Decimal.parse('4.0');
final Decimal _zeroPct = Decimal.parse('0.0');

class CurrencyHolding {
  const CurrencyHolding({
    required this.currency,
    required this.nativeBalance,
    required this.baseBalance,
    required this.assetsBase,
    required this.liabilitiesBase,
    required this.accountCount,
  });

  final String currency;
  final Decimal nativeBalance;
  final Decimal baseBalance;
  final Decimal assetsBase;
  final Decimal liabilitiesBase;
  final int accountCount;
}

class NetWorthPoint {
  const NetWorthPoint({
    required this.month,
    required this.label,
    required this.assets,
    required this.liabilities,
    required this.netWorth,
    required this.svgX,
    required this.svgY,
  });

  final String month;
  final String label;
  final Decimal assets;
  final Decimal liabilities;
  final Decimal netWorth;
  final Decimal svgX;
  final Decimal svgY;
}

class NetWorthTrend {
  const NetWorthTrend({
    required this.currency,
    required this.months,
    required this.currentNetWorth,
    required this.currentAssets,
    required this.currentLiabilities,
    required this.changeAmount,
    required this.changePercentage,
    required this.minValue,
    required this.maxValue,
    required this.points,
    required this.polylinePoints,
    required this.areaPoints,
    required this.currencyBreakdown,
  });

  final String currency;
  final int months;
  final Decimal currentNetWorth;
  final Decimal currentAssets;
  final Decimal currentLiabilities;
  final Decimal changeAmount;
  final Decimal? changePercentage;
  final Decimal minValue;
  final Decimal maxValue;
  final List<NetWorthPoint> points;
  final String polylinePoints;
  final String areaPoints;
  final List<CurrencyHolding> currencyBreakdown;
}

class MonthlyComparisonPoint {
  const MonthlyComparisonPoint({
    required this.month,
    required this.label,
    required this.income,
    required this.expenses,
    required this.netCashFlow,
    required this.incomeBarHeight,
    required this.expenseBarHeight,
  });

  final String month;
  final String label;
  final Decimal income;
  final Decimal expenses;
  final Decimal netCashFlow;
  final Decimal incomeBarHeight;
  final Decimal expenseBarHeight;
}

class MonthlyComparisonSummary {
  const MonthlyComparisonSummary({
    required this.currency,
    required this.months,
    required this.points,
    required this.totalIncome,
    required this.totalExpenses,
    required this.netCashFlow,
    required this.averageMonthlyExpense,
    required this.maxMonthlyAmount,
  });

  final String currency;
  final int months;
  final List<MonthlyComparisonPoint> points;
  final Decimal totalIncome;
  final Decimal totalExpenses;
  final Decimal netCashFlow;
  final Decimal averageMonthlyExpense;
  final Decimal maxMonthlyAmount;
}

class AnalyticsOverview {
  const AnalyticsOverview({
    required this.currency,
    required this.months,
    required this.netWorth,
    required this.monthlyComparison,
  });

  final String currency;
  final int months;
  final NetWorthTrend netWorth;
  final MonthlyComparisonSummary monthlyComparison;
}

class AnnualSummary {
  const AnnualSummary({
    required this.year,
    required this.currency,
    required this.totalIncome,
    required this.totalExpenses,
    required this.netSavings,
    required this.savingsRate,
    required this.monthlyPoints,
    required this.categoryBreakdown,
  });

  final int year;
  final String currency;
  final Decimal totalIncome;
  final Decimal totalExpenses;
  final Decimal netSavings;
  final Decimal? savingsRate;
  final List<MonthlyComparisonPoint> monthlyPoints;
  final List<CategoryBreakdownItem> categoryBreakdown;
}

int parseMonthsRange(int? months) {
  final resolved = months ?? 6;
  if (!allowedAnalyticsMonths.contains(resolved)) {
    throw const ValidationError('分析區間僅支援 6 或 12 個月。');
  }
  return resolved;
}

int parseYearParam(int? year, {DateTime? today}) {
  final resolved = year ?? (today ?? DateTime.now()).year;
  if (resolved < 1900 || resolved > 2100) {
    throw const ValidationError('年份超出有效範圍（1900 至 2100）。');
  }
  return resolved;
}

/// Return chronological `(year, month)` pairs ending at [today]'s month.
List<(int year, int month)> recentMonthKeys(int months, {DateTime? today}) {
  final ref = today ?? DateTime.now();
  final anchor = ref.year * 12 + (ref.month - 1);
  final result = <(int, int)>[];
  for (var offset = months - 1; offset >= 0; offset--) {
    final idx = anchor - offset;
    final y = (idx / 12).floor();
    final zeroM = idx - y * 12;
    result.add((y, zeroM + 1));
  }
  return result;
}

String _shortMonthLabel(String monthKey) {
  final monthNum = int.parse(monthKey.split('-')[1]);
  return '$monthNum月';
}

Decimal _quantizeCoord(Decimal value) => value.round(scale: 1);

String _formatFixed1(Decimal value) => value.round(scale: 1).toStringAsFixed(1);

/// Build historical Net Worth series and pure-Decimal polyline/area coordinates.
NetWorthTrend buildNetWorthTrend(
  String currency,
  int months,
  List<(String monthKey, Decimal assets, Decimal liabilities)> rawPoints,
  List<CurrencyHolding> currencyBreakdown,
) {
  if (rawPoints.isEmpty) {
    return NetWorthTrend(
      currency: currency,
      months: months,
      currentNetWorth: zeroMoney,
      currentAssets: zeroMoney,
      currentLiabilities: zeroMoney,
      changeAmount: zeroMoney,
      changePercentage: null,
      minValue: zeroMoney,
      maxValue: zeroMoney,
      points: const [],
      polylinePoints: '',
      areaPoints: '',
      currencyBreakdown: List<CurrencyHolding>.of(currencyBreakdown),
    );
  }

  final normalized =
      <(String monthKey, Decimal assets, Decimal liabilities, Decimal netWorth)>[
    for (final (monthKey, rawAssets, rawLiabilities) in rawPoints)
      (
        monthKey,
        quantizeMoney(rawAssets),
        quantizeMoney(rawLiabilities),
        quantizeMoney(quantizeMoney(rawAssets) - quantizeMoney(rawLiabilities)),
      ),
  ];

  var minValue = normalized.first.$4;
  var maxValue = normalized.first.$4;
  for (final row in normalized) {
    if (row.$4 < minValue) minValue = row.$4;
    if (row.$4 > maxValue) maxValue = row.$4;
  }
  final span = maxValue - minValue;

  final count = normalized.length;
  final xSpan = _svgXRight - _svgXLeft;
  final ySpan = _svgYBottom - _svgYTop;

  final points = <NetWorthPoint>[];
  for (var idx = 0; idx < count; idx++) {
    final (monthKey, assets, liabilities, netWorth) = normalized[idx];
    final Decimal svgX;
    if (count == 1) {
      svgX = _quantizeCoord(
        ((_svgXLeft + _svgXRight) / Decimal.fromInt(2))
            .toDecimal(scaleOnInfinitePrecision: 10),
      );
    } else {
      svgX = _quantizeCoord(
        _svgXLeft +
            ((xSpan * Decimal.fromInt(idx)) / Decimal.fromInt(count - 1))
                .toDecimal(scaleOnInfinitePrecision: 10),
      );
    }

    final Decimal svgY;
    if (span == zeroMoney) {
      svgY = _svgYMid;
    } else {
      svgY = _quantizeCoord(
        _svgYBottom -
            (((netWorth - minValue) * ySpan) / span)
                .toDecimal(scaleOnInfinitePrecision: 10),
      );
    }

    points.add(
      NetWorthPoint(
        month: monthKey,
        label: _shortMonthLabel(monthKey),
        assets: assets,
        liabilities: liabilities,
        netWorth: netWorth,
        svgX: svgX,
        svgY: svgY,
      ),
    );
  }

  final polylinePoints = [
    for (final pt in points) '${_formatFixed1(pt.svgX)},${_formatFixed1(pt.svgY)}',
  ].join(' ');
  final baseline = _formatFixed1(_svgYBottom);
  final areaPoints =
      '${_formatFixed1(points.first.svgX)},$baseline $polylinePoints ${_formatFixed1(points.last.svgX)},$baseline';

  final firstPoint = points.first;
  final lastPoint = points.last;
  final changeAmount = quantizeMoney(lastPoint.netWorth - firstPoint.netWorth);
  final Decimal? changePercentage;
  if (firstPoint.netWorth != zeroMoney) {
    changePercentage = ((changeAmount * _hundred) / firstPoint.netWorth.abs())
        .toDecimal(scaleOnInfinitePrecision: 10)
        .round(scale: 1);
  } else {
    changePercentage = null;
  }

  return NetWorthTrend(
    currency: currency,
    months: months,
    currentNetWorth: lastPoint.netWorth,
    currentAssets: lastPoint.assets,
    currentLiabilities: lastPoint.liabilities,
    changeAmount: changeAmount,
    changePercentage: changePercentage,
    minValue: minValue,
    maxValue: maxValue,
    points: points,
    polylinePoints: polylinePoints,
    areaPoints: areaPoints,
    currencyBreakdown: List<CurrencyHolding>.of(currencyBreakdown),
  );
}

Decimal _barHeightPct(Decimal amount, Decimal maxAmount) {
  if (amount <= zeroMoney || maxAmount <= zeroMoney) {
    return _zeroPct;
  }
  final pct = _quantizeCoord(
    ((amount * _hundred) / maxAmount).toDecimal(scaleOnInfinitePrecision: 10),
  );
  return pct > _minVisibleBarPct ? pct : _minVisibleBarPct;
}

/// Build multi-month Income vs Expense comparison with Decimal bar heights.
MonthlyComparisonSummary buildMonthlyComparison(
  String currency,
  int months,
  List<(String monthKey, Decimal income, Decimal expenses)> rawPoints,
) {
  final normalized = [
    for (final (m, inc, exp) in rawPoints)
      (m, quantizeMoney(inc), quantizeMoney(exp)),
  ];

  var maxMonthlyAmount = zeroMoney;
  for (final (_, inc, exp) in normalized) {
    final rowMax = inc >= exp ? inc : exp;
    if (rowMax > maxMonthlyAmount) {
      maxMonthlyAmount = rowMax;
    }
  }

  final points = <MonthlyComparisonPoint>[];
  var totalIncome = zeroMoney;
  var totalExpenses = zeroMoney;

  for (final (monthKey, income, expenses) in normalized) {
    totalIncome += income;
    totalExpenses += expenses;
    points.add(
      MonthlyComparisonPoint(
        month: monthKey,
        label: _shortMonthLabel(monthKey),
        income: income,
        expenses: expenses,
        netCashFlow: quantizeMoney(income - expenses),
        incomeBarHeight: _barHeightPct(income, maxMonthlyAmount),
        expenseBarHeight: _barHeightPct(expenses, maxMonthlyAmount),
      ),
    );
  }

  totalIncome = quantizeMoney(totalIncome);
  totalExpenses = quantizeMoney(totalExpenses);
  final netCashFlow = quantizeMoney(totalIncome - totalExpenses);
  final avgExpense = points.isNotEmpty
      ? quantizeMoney(
          (totalExpenses / Decimal.fromInt(points.length))
              .toDecimal(scaleOnInfinitePrecision: 10),
        )
      : zeroMoney;

  return MonthlyComparisonSummary(
    currency: currency,
    months: months,
    points: points,
    totalIncome: totalIncome,
    totalExpenses: totalExpenses,
    netCashFlow: netCashFlow,
    averageMonthlyExpense: avgExpense,
    maxMonthlyAmount: quantizeMoney(maxMonthlyAmount),
  );
}

/// Build full calendar-year summary, savings rate, and Category spending breakdown.
AnnualSummary buildAnnualSummary(
  int year,
  String currency,
  List<(String monthKey, Decimal income, Decimal expenses)> monthlyRaw,
  List<CategoryBreakdownInput> categoryExpenses,
) {
  final comparison = buildMonthlyComparison(currency, 12, monthlyRaw);
  final netSavings =
      quantizeMoney(comparison.totalIncome - comparison.totalExpenses);
  final Decimal? savingsRate;
  if (comparison.totalIncome > zeroMoney) {
    savingsRate = ((netSavings * _hundred) / comparison.totalIncome)
        .toDecimal(scaleOnInfinitePrecision: 10)
        .round(scale: 1);
  } else {
    savingsRate = null;
  }

  final breakdown = computeCategoryBreakdown(
    categoryExpenses,
    comparison.totalExpenses,
  );
  return AnnualSummary(
    year: year,
    currency: currency,
    totalIncome: comparison.totalIncome,
    totalExpenses: comparison.totalExpenses,
    netSavings: netSavings,
    savingsRate: savingsRate,
    monthlyPoints: comparison.points,
    categoryBreakdown: breakdown,
  );
}

String _csvCell(String raw) {
  if (raw.contains(',') ||
      raw.contains('"') ||
      raw.contains('\n') ||
      raw.contains('\r')) {
    return '"${raw.replaceAll('"', '""')}"';
  }
  return raw;
}

String _csvRow(List<String> cells) => cells.map(_csvCell).join(',');

/// Render an [AnnualSummary] to UTF-8 BOM CSV with Traditional Chinese headers.
String renderAnnualSummaryCsv(AnnualSummary summary) {
  final rows = <String>[];
  final savingsRateStr =
      summary.savingsRate != null ? _formatFixed1(summary.savingsRate!) : '--';

  rows.add(_csvRow(['PocketLedger 年度財務摘要']));
  rows.add(_csvRow(['年份', '${summary.year}']));
  rows.add(_csvRow(['基準貨幣', summary.currency]));
  rows.add(_csvRow(['全年總收入', formatMoneyString(summary.totalIncome)]));
  rows.add(_csvRow(['全年總支出', formatMoneyString(summary.totalExpenses)]));
  rows.add(_csvRow(['全年淨儲蓄', formatMoneyString(summary.netSavings)]));
  rows.add(_csvRow(['儲蓄率(%)', savingsRateStr]));

  rows.add('');
  rows.add(_csvRow(['月度收支明細']));
  rows.add(_csvRow(['月份', '收入', '支出', '淨結餘']));
  for (final pt in summary.monthlyPoints) {
    rows.add(
      _csvRow([
        pt.month,
        formatMoneyString(pt.income),
        formatMoneyString(pt.expenses),
        formatMoneyString(pt.netCashFlow),
      ]),
    );
  }

  rows.add('');
  rows.add(_csvRow(['年度分類支出']));
  rows.add(_csvRow(['分類', '支出金額', '佔比(%)']));
  for (final item in summary.categoryBreakdown) {
    rows.add(
      _csvRow([
        item.categoryName,
        formatMoneyString(item.total),
        _formatFixed1(item.percentage),
      ]),
    );
  }

  return '\uFEFF${rows.join('\r\n')}\r\n';
}
