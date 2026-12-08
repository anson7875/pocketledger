import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/fx.dart';
import 'package:pocketledger_mobile/domain/money.dart';

void main() {
  group('FX domain precision & validation', () {
    test('quantizeRate enforces 6-decimal ROUND_HALF_UP and forbids floats', () {
      expect(formatRateString(quantizeRate('7.78')), '7.780000');
      expect(formatRateString(quantizeRate('0.0521235')), '0.052124');
      expect(formatRateString(quantizeRate(1)), '1.000000');
      expect(() => quantizeRate(7.78), throwsArgumentError);
      expect(() => quantizeRate(true), throwsArgumentError);
      expect(() => quantizeRate('0'), throwsRangeError);
      expect(() => quantizeRate('-1.2'), throwsRangeError);
    });

    test('normalizeCurrency validates 3-letter ASCII codes', () {
      expect(normalizeCurrency(' hkd '), 'HKD');
      expect(
        () => normalizeCurrency('HK'),
        throwsA(isA<ValidationError>()),
      );
      expect(
        () => normalizeCurrency('HK1'),
        throwsA(isA<ValidationError>()),
      );
    });

    test('convertAmount & deriveCrossRate preserve Decimal precision', () {
      final converted = convertAmount(
        quantizeMoney('1000.00'),
        quantizeRate('0.052000'),
      );
      expect(formatMoneyString(converted), '52.00');

      final cross = deriveCrossRate(
        Decimal.parse('7.780000'),
        Decimal.parse('0.052000'),
      );
      // 7.78 / 0.052 = 149.615384615... -> 149.615385
      expect(formatRateString(cross), '149.615385');
    });
  });
}
