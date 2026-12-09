import 'package:decimal/decimal.dart';

import 'money.dart';

final Decimal _hundred = Decimal.fromInt(100);
final Decimal _hundredPct = Decimal.parse('100.0');
final Decimal _warningThresholdPct = Decimal.parse('80.0');
final Decimal _zeroPct = Decimal.parse('0.0');

enum BudgetStatus {
  ok('ok'),
  warning('warning'),
  exceeded('exceeded');

  const BudgetStatus(this.value);
  final String value;
}

class MonthlyBudgetSummary {
  const MonthlyBudgetSummary({
    required this.budgetAmount,
    required this.spentAmount,
    required this.remainingAmount,
    required this.usagePercentage,
    required this.barWidthPercentage,
    required this.status,
  });

  final Decimal budgetAmount;
  final Decimal spentAmount;
  final Decimal remainingAmount;
  final Decimal usagePercentage;
  final Decimal barWidthPercentage;
  final BudgetStatus status;
}

/// Compute remaining allowance, utilization percentage, and warning/exceeded status.
MonthlyBudgetSummary computeBudgetSummary(
  Decimal budgetAmount,
  Decimal spentAmount,
) {
  final qBudget = quantizeMoney(budgetAmount);
  final qSpent = quantizeMoney(spentAmount);
  final remaining = quantizeMoney(qBudget - qSpent);

  final rawPct = ((qSpent * _hundred) / qBudget)
      .toDecimal(scaleOnInfinitePrecision: 10)
      .round(scale: 1);
  final usagePct = rawPct > _zeroPct ? rawPct : _zeroPct;
  final barWidth = usagePct < _hundredPct ? usagePct : _hundredPct;

  final BudgetStatus status;
  if (qSpent > qBudget) {
    status = BudgetStatus.exceeded;
  } else if (usagePct >= _warningThresholdPct) {
    status = BudgetStatus.warning;
  } else {
    status = BudgetStatus.ok;
  }

  return MonthlyBudgetSummary(
    budgetAmount: qBudget,
    spentAmount: qSpent,
    remainingAmount: remaining,
    usagePercentage: usagePct,
    barWidthPercentage: barWidth,
    status: status,
  );
}
