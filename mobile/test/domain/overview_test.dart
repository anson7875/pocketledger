import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/overview.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/overview.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;

  group('month helpers golden vectors', () {
    final validMonths = payload['valid_months'] as List<dynamic>;
    for (final rawCase in validMonths) {
      final item = rawCase as Map<String, dynamic>;
      final input = item['input'] as String?;
      final today = DateTime.parse(item['today'] as String);
      final expectedYear = item['year'] as int;
      final expectedMonth = item['month'] as int;
      final expectedStart = item['start_date'] as String;
      final expectedEnd = item['end_date'] as String;
      final expectedPrev = item['prev_month'] as String;
      final expectedNext = item['next_month'] as String;

      test('parseMonthParam($input)', () {
        final (year, month) = parseMonthParam(input, today: today);
        expect(year, expectedYear);
        expect(month, expectedMonth);

        final (startD, endD) = monthDateRange(year, month);
        expect(_fmtIso(startD), expectedStart);
        expect(_fmtIso(endD), expectedEnd);
        expect(shiftMonth(year, month, -1), expectedPrev);
        expect(shiftMonth(year, month, 1), expectedNext);
      });
    }

    final invalidMonths = payload['invalid_months'] as List<dynamic>;
    for (final bad in invalidMonths) {
      test('rejects invalid month "$bad"', () {
        expect(
          () => parseMonthParam(bad as String),
          throwsA(isA<ValidationError>()),
        );
      });
    }
  });

  group('computeCategoryBreakdown golden vectors', () {
    final cases = payload['breakdown_cases'] as List<dynamic>;
    for (final rawCase in cases) {
      final scenario = rawCase as Map<String, dynamic>;
      final name = scenario['name'] as String;
      final totalExpenses = Decimal.parse(scenario['total_expenses'] as String);
      final rawExpenses = scenario['expenses'] as List<dynamic>;
      final expenses = [
        for (final raw in rawExpenses)
          CategoryBreakdownInput(
            categoryId: (raw as Map<String, dynamic>)['category_id'] as int,
            categoryName: raw['category_name'] as String,
            amount: Decimal.parse(raw['amount'] as String),
          ),
      ];
      final expected = scenario['expected'] as List<dynamic>;

      test('scenario: $name', () {
        final actual = computeCategoryBreakdown(expenses, totalExpenses);
        expect(actual.length, expected.length);
        for (var i = 0; i < actual.length; i++) {
          final a = actual[i];
          final e = expected[i] as Map<String, dynamic>;
          expect(a.categoryId, e['category_id']);
          expect(a.categoryName, e['category_name']);
          expect(formatMoneyString(a.total), e['total']);
          expect(a.percentage.toStringAsFixed(1), e['percentage']);
          expect(a.color, e['color']);
          expect(a.dashLength.toStringAsFixed(1), e['dash_length']);
          expect(a.dashGap.toStringAsFixed(1), e['dash_gap']);
          expect(a.dashOffset.toStringAsFixed(1), e['dash_offset']);
        }
      });
    }
  });
}

String _fmtIso(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}
