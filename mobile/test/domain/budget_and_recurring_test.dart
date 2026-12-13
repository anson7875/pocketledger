import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/converters.dart';
import 'package:pocketledger_mobile/domain/budget.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/recurring.dart';

Map<String, dynamic> _loadVectors(String name) {
  final direct = File('../shared/test_vectors/$name');
  final fallback = File('shared/test_vectors/$name');
  final file = direct.existsSync() ? direct : fallback;
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  test('budget domain matches Python golden vectors', () {
    final vectors = _loadVectors('budget.json');
    for (final raw in vectors['cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final expected = tc['expected'] as Map<String, dynamic>;
      final summary = computeBudgetSummary(
        Decimal.parse(tc['budget'] as String),
        Decimal.parse(tc['spent'] as String),
      );
      expect(formatMoneyString(summary.budgetAmount), expected['budget_amount']);
      expect(formatMoneyString(summary.spentAmount), expected['spent_amount']);
      expect(
        formatMoneyString(summary.remainingAmount),
        expected['remaining_amount'],
      );
      expect(
        summary.usagePercentage.toStringAsFixed(1),
        expected['usage_percentage'],
      );
      expect(
        summary.barWidthPercentage.toStringAsFixed(1),
        expected['bar_width_percentage'],
      );
      expect(summary.status.value, expected['status']);
    }
  });

  test('recurring domain matches Python golden vectors', () {
    final vectors = _loadVectors('recurring.json');

    for (final raw in vectors['monthly_day_cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final actual = computeMonthlyDay(
        tc['year'] as int,
        tc['month'] as int,
        tc['day'] as int,
      );
      expect(IsoDateTextConverter.formatIsoDate(actual), tc['expected']);
    }

    for (final raw in vectors['nth_weekday_cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final actual = computeNthWeekdayInMonth(
        tc['year'] as int,
        tc['month'] as int,
        tc['weekday'] as int,
        tc['nth'] as int,
      );
      expect(IsoDateTextConverter.formatIsoDate(actual), tc['expected']);
    }

    for (final raw in vectors['schedule_cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final freq = RecurringFrequency.fromValue(tc['frequency'] as String);
      final start = DateTime.parse(tc['start_on'] as String);
      final dom = tc['day_of_month'] as int?;
      final wd = tc['weekday'] as int?;
      final nth = tc['nth_weekday'] as int?;

      final firstDt = firstOccurrenceOnOrAfter(
        freq,
        start,
        dayOfMonth: dom,
        weekday: wd,
        nthWeekday: nth,
      );
      final nextDt = nextOccurrenceAfter(
        freq,
        firstDt,
        dayOfMonth: dom,
        weekday: wd,
        nthWeekday: nth,
      );
      final label = formatScheduleLabel(
        freq,
        dayOfMonth: dom,
        weekday: wd,
        nthWeekday: nth,
      );

      expect(
        IsoDateTextConverter.formatIsoDate(firstDt),
        tc['expected_first'],
      );
      expect(
        IsoDateTextConverter.formatIsoDate(nextDt),
        tc['expected_next'],
      );
      expect(label, tc['expected_label']);
    }

    expect(
      () => firstOccurrenceOnOrAfter(
        RecurringFrequency.monthlyDay,
        DateTime(2026, 1, 1),
        dayOfMonth: 32,
      ),
      throwsA(isA<ValidationError>()),
    );
  });
}
