import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/money.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/money.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;

  group('quantizeMoney golden vectors', () {
    final cases = payload['quantize_cases'] as List<dynamic>;
    for (final rawCase in cases) {
      final testCase = rawCase as Map<String, dynamic>;
      final input = testCase['input'] as Object;
      final expected = testCase['expected'] as String;

      test('quantizeMoney($input) == $expected', () {
        final actual = quantizeMoney(input);
        expect(formatMoneyString(actual), expected);
      });
    }

    test('matches exact Decimal input', () {
      final actual = quantizeMoney(Decimal.parse('1.005'));
      expect(formatMoneyString(actual), '1.01');
    });
  });

  group('formatMoney golden vectors', () {
    final cases = payload['format_cases'] as List<dynamic>;
    for (final rawCase in cases) {
      final testCase = rawCase as Map<String, dynamic>;
      final amount = testCase['amount'] as String;
      final currency = testCase['currency'] as String;
      final expected = testCase['expected'] as String;

      test('formatMoney($amount, $currency) == $expected', () {
        final actual = formatMoney(quantizeMoney(amount), currency: currency);
        expect(actual, expected);
      });
    }
  });

  group('guardrails against invalid and floating-point inputs', () {
    final invalidInputs = payload['invalid_inputs'] as List<dynamic>;
    for (final rawInvalid in invalidInputs) {
      final value = rawInvalid as String;
      test('rejects invalid string "$value"', () {
        expect(() => quantizeMoney(value), throwsFormatException);
      });
    }

    test('forbids double inputs', () {
      expect(() => quantizeMoney(12.34), throwsArgumentError);
    });

    test('forbids bool inputs', () {
      expect(() => quantizeMoney(true), throwsArgumentError);
    });
  });
}
