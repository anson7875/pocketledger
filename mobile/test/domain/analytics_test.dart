import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/analytics.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/overview.dart';

Map<String, dynamic> _loadVectors(String name) {
  final direct = File('../shared/test_vectors/$name');
  final fallback = File('shared/test_vectors/$name');
  final file = direct.existsSync() ? direct : fallback;
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  test('analytics domain matches Python golden vectors', () {
    final vectors = _loadVectors('analytics.json');
    final today = DateTime(2026, 12, 8);

    final keys6 = [
      for (final (y, m) in recentMonthKeys(6, today: today))
        formatMonthKey(y, m),
    ];
    final keys12 = [
      for (final (y, m) in recentMonthKeys(12, today: today))
        formatMonthKey(y, m),
    ];
    expect(keys6, vectors['keys6']);
    expect(keys12, vectors['keys12']);

    final rawNw = [
      for (final row in vectors['raw_nw'] as List<dynamic>)
        (
          (row as List<dynamic>)[0] as String,
          Decimal.parse(row[1] as String),
          Decimal.parse(row[2] as String),
        ),
    ];
    final trend = buildNetWorthTrend('HKD', 6, rawNw, const []);
    final expTrend = vectors['expected_trend'] as Map<String, dynamic>;
    expect(
      formatMoneyString(trend.currentNetWorth),
      expTrend['current_net_worth'],
    );
    expect(formatMoneyString(trend.changeAmount), expTrend['change_amount']);
    expect(
      trend.changePercentage?.toStringAsFixed(1),
      expTrend['change_percentage'],
    );
    expect(formatMoneyString(trend.minValue), expTrend['min_value']);
    expect(formatMoneyString(trend.maxValue), expTrend['max_value']);
    expect(trend.polylinePoints, expTrend['polyline_points']);
    expect(trend.areaPoints, expTrend['area_points']);

    final flatTrend = buildNetWorthTrend(
      'HKD',
      6,
      [('2026-12', Decimal.parse('1000.00'), Decimal.zero)],
      const [],
    );
    final expFlat =
        vectors['expected_single_flat_trend'] as Map<String, dynamic>;
    expect(flatTrend.points[0].svgX.toStringAsFixed(1), expFlat['svg_x']);
    expect(flatTrend.points[0].svgY.toStringAsFixed(1), expFlat['svg_y']);
    expect(
      flatTrend.changePercentage?.toStringAsFixed(1),
      expFlat['change_percentage'],
    );

    final rawComp = [
      for (final row in vectors['raw_comp'] as List<dynamic>)
        (
          (row as List<dynamic>)[0] as String,
          Decimal.parse(row[1] as String),
          Decimal.parse(row[2] as String),
        ),
    ];
    final comp = buildMonthlyComparison('HKD', 6, rawComp);
    final expComp = vectors['expected_comp'] as Map<String, dynamic>;
    expect(formatMoneyString(comp.totalIncome), expComp['total_income']);
    expect(formatMoneyString(comp.totalExpenses), expComp['total_expenses']);
    expect(formatMoneyString(comp.netCashFlow), expComp['net_cash_flow']);
    expect(
      formatMoneyString(comp.averageMonthlyExpense),
      expComp['average_monthly_expense'],
    );
    expect(
      formatMoneyString(comp.maxMonthlyAmount),
      expComp['max_monthly_amount'],
    );
    final expCompPts = expComp['points'] as List<dynamic>;
    for (var i = 0; i < comp.points.length; i++) {
      final p = expCompPts[i] as Map<String, dynamic>;
      expect(
        comp.points[i].incomeBarHeight.toStringAsFixed(1),
        p['income_bar_height'],
      );
      expect(
        comp.points[i].expenseBarHeight.toStringAsFixed(1),
        p['expense_bar_height'],
      );
    }

    final annualInput = vectors['annual_input'] as Map<String, dynamic>;
    final annualMonthly = [
      for (final row in annualInput['monthly'] as List<dynamic>)
        (
          (row as List<dynamic>)[0] as String,
          Decimal.parse(row[1] as String),
          Decimal.parse(row[2] as String),
        ),
    ];
    final annualCats = [
      for (final row in annualInput['cats'] as List<dynamic>)
        CategoryBreakdownInput(
          categoryId: (row as List<dynamic>)[0] as int,
          categoryName: row[1] as String,
          amount: Decimal.parse(row[2] as String),
        ),
    ];
    final annual = buildAnnualSummary(
      annualInput['year'] as int,
      'HKD',
      annualMonthly,
      annualCats,
    );
    final expAnnual = vectors['expected_annual'] as Map<String, dynamic>;
    expect(formatMoneyString(annual.totalIncome), expAnnual['total_income']);
    expect(
      formatMoneyString(annual.totalExpenses),
      expAnnual['total_expenses'],
    );
    expect(formatMoneyString(annual.netSavings), expAnnual['net_savings']);
    expect(annual.savingsRate?.toStringAsFixed(1), expAnnual['savings_rate']);
    expect(renderAnnualSummaryCsv(annual), expAnnual['csv']);
  });
}
