import 'package:decimal/decimal.dart';

import 'errors.dart';
import 'money.dart';

final Decimal _hundred = Decimal.fromInt(100);
final Decimal _ringTotal = Decimal.parse('100.0');

const List<String> categoryChartColors = [
  '#10B981',
  '#0EA5E9',
  '#F59E0B',
  '#8B5CF6',
  '#F43F5E',
  '#14B8A6',
  '#6366F1',
  '#64748B',
];

class CategoryBreakdownInput {
  const CategoryBreakdownInput({
    required this.categoryId,
    required this.categoryName,
    required this.amount,
  });

  final int categoryId;
  final String categoryName;
  final Decimal amount;
}

class CategoryBreakdownItem {
  const CategoryBreakdownItem({
    required this.categoryId,
    required this.categoryName,
    required this.total,
    required this.percentage,
    required this.color,
    required this.dashLength,
    required this.dashGap,
    required this.dashOffset,
  });

  final int categoryId;
  final String categoryName;
  final Decimal total;
  final Decimal percentage;
  final String color;
  final Decimal dashLength;
  final Decimal dashGap;
  final Decimal dashOffset;
}

/// Parse a `YYYY-MM` month string or default to [today]'s year and month.
(int year, int month) parseMonthParam(String? month, {DateTime? today}) {
  if (month == null || month.trim().isEmpty) {
    final ref = today ?? DateTime.now();
    return (ref.year, ref.month);
  }

  final cleaned = month.trim();
  final parts = cleaned.split('-');
  if (parts.length != 2 || parts[0].length != 4 || parts[1].length != 2) {
    throw const ValidationError('月份格式必須為 YYYY-MM（例如 2026-12）。');
  }

  final year = int.tryParse(parts[0]);
  final monthNum = int.tryParse(parts[1]);
  if (year == null || monthNum == null) {
    throw const ValidationError('月份格式必須為 YYYY-MM（例如 2026-12）。');
  }

  if (year < 1900 || year > 2100 || monthNum < 1 || monthNum > 12) {
    throw const ValidationError('月份數值超出有效範圍。');
  }
  return (year, monthNum);
}

/// Format `(year, month)` as `YYYY-MM`.
String formatMonthKey(int year, int month) {
  final y = year.toString().padLeft(4, '0');
  final m = month.toString().padLeft(2, '0');
  return '$y-$m';
}

/// Return inclusive `(firstDay, lastDay)` local dates for the given calendar month.
(DateTime firstDay, DateTime lastDay) monthDateRange(int year, int month) {
  final firstDay = DateTime(year, month, 1);
  // Day 0 of month+1 is the last day of `month`.
  final lastDay = DateTime(year, month + 1, 0);
  return (firstDay, lastDay);
}

/// Shift a calendar month by [delta] months and return `YYYY-MM`.
String shiftMonth(int year, int month, int delta) {
  final totalMonths = year * 12 + (month - 1) + delta;
  final shiftedYear = (totalMonths / 12).floor();
  final shiftedZeroMonth = totalMonths - shiftedYear * 12;
  return formatMonthKey(shiftedYear, shiftedZeroMonth + 1);
}

/// Aggregate Expense amounts by Category with [Decimal] percentages.
List<CategoryBreakdownItem> computeCategoryBreakdown(
  List<CategoryBreakdownInput> expenses,
  Decimal totalExpenses,
) {
  if (expenses.isEmpty || totalExpenses <= zeroMoney) {
    return const [];
  }

  final totalsByCat = <int, (String name, Decimal total)>{};
  for (final row in expenses) {
    final qAmount = quantizeMoney(row.amount);
    final existing = totalsByCat[row.categoryId];
    if (existing != null) {
      totalsByCat[row.categoryId] = (existing.$1, existing.$2 + qAmount);
    } else {
      totalsByCat[row.categoryId] = (row.categoryName, qAmount);
    }
  }

  final sortedRows = totalsByCat.entries.toList()
    ..sort((a, b) {
      final byTotalDesc = b.value.$2.compareTo(a.value.$2);
      if (byTotalDesc != 0) {
        return byTotalDesc;
      }
      return a.value.$1.compareTo(b.value.$1);
    });

  final items = <CategoryBreakdownItem>[];
  var cumulative = Decimal.zero;
  final lastIdx = sortedRows.length - 1;

  for (var idx = 0; idx < sortedRows.length; idx++) {
    final entry = sortedRows[idx];
    final catId = entry.key;
    final catName = entry.value.$1;
    final catTotal = entry.value.$2;

    final pct = ((catTotal * _hundred) / totalExpenses)
        .toDecimal(scaleOnInfinitePrecision: 10)
        .round(scale: 1);

    final Decimal dashLength;
    if (idx == lastIdx) {
      final remaining = _ringTotal - cumulative;
      dashLength = remaining > Decimal.zero ? remaining : Decimal.zero;
    } else {
      dashLength = pct;
    }

    final gapRaw = _ringTotal - dashLength;
    final dashGap = gapRaw > Decimal.zero ? gapRaw : Decimal.zero;
    final dashOffset = cumulative == Decimal.zero ? Decimal.zero : -cumulative;
    cumulative += dashLength;

    items.add(
      CategoryBreakdownItem(
        categoryId: catId,
        categoryName: catName,
        total: quantizeMoney(catTotal),
        percentage: pct,
        color: categoryChartColors[idx % categoryChartColors.length],
        dashLength: dashLength,
        dashGap: dashGap,
        dashOffset: dashOffset,
      ),
    );
  }

  return items;
}
