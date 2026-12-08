import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/fx.dart';
import 'package:pocketledger_mobile/domain/money.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/fx.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;

  group('FX domain golden vectors', () {
    test('defaultHkdRates match Python DEFAULT_HKD_RATES', () {
      final expectedMap =
          payload['default_hkd_rates'] as Map<String, dynamic>;
      expect(defaultHkdRates.length, expectedMap.length);
      for (final entry in expectedMap.entries) {
        expect(
          formatRateString(defaultHkdRates[entry.key]!),
          entry.value as String,
        );
      }
    });

    final validNorm = payload['normalize_valid'] as List<dynamic>;
    for (final rawCase in validNorm) {
      final item = rawCase as Map<String, dynamic>;
      test('normalizeCurrency("${item['input']}") == ${item['expected']}', () {
        expect(normalizeCurrency(item['input'] as String), item['expected']);
      });
    }

    final invalidNorm = payload['normalize_invalid'] as List<dynamic>;
    for (final bad in invalidNorm) {
      test('normalizeCurrency rejects "$bad"', () {
        expect(
          () => normalizeCurrency(bad as String),
          throwsA(isA<ValidationError>()),
        );
      });
    }

    final quantizeCases = payload['quantize_rate_cases'] as List<dynamic>;
    for (final rawCase in quantizeCases) {
      final item = rawCase as Map<String, dynamic>;
      final input = item['input'] as Object;
      final expected = item['expected'] as String;
      test('quantizeRate($input) == $expected', () {
        expect(formatRateString(quantizeRate(input)), expected);
      });
    }

    final convertCases = payload['convert_cases'] as List<dynamic>;
    for (final rawCase in convertCases) {
      final item = rawCase as Map<String, dynamic>;
      final amount = item['amount'] as String;
      final rate = item['rate'] as String;
      final expected = item['expected'] as String;
      test('convertAmount($amount, $rate) == $expected', () {
        final actual = convertAmount(
          quantizeMoney(amount),
          quantizeRate(rate),
        );
        expect(formatMoneyString(actual), expected);
      });
    }

    final crossCases = payload['cross_rate_cases'] as List<dynamic>;
    for (final rawCase in crossCases) {
      final item = rawCase as Map<String, dynamic>;
      final fromToBase = item['from_to_base'] as String;
      final toToBase = item['to_to_base'] as String;
      final expected = item['expected'] as String;
      test('deriveCrossRate($fromToBase, $toToBase) == $expected', () {
        final actual = deriveCrossRate(
          Decimal.parse(fromToBase),
          Decimal.parse(toToBase),
        );
        expect(formatRateString(actual), expected);
      });
    }
  });

  group('FX guardrails', () {
    test('forbids double, bool, zero, and negative rates', () {
      expect(() => quantizeRate(7.78), throwsArgumentError);
      expect(() => quantizeRate(true), throwsArgumentError);
      expect(() => quantizeRate('0'), throwsRangeError);
      expect(() => quantizeRate('-1.2'), throwsRangeError);
    });
  });
}
