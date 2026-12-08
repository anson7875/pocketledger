import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/fx_api/fx_fetchers.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/fx.dart';

void main() {
  group('Coinbase & OpenErApi payload parsers', () {
    test('parseCoinbaseRatesPayload inverts string rates accurately', () {
      const sample = '''
      {
        "data": {
          "currency": "HKD",
          "rates": {
            "HKD": "1.0",
            "USD": "0.12853470437",
            "JPY": "19.2307692308",
            "XXX": "9.99"
          }
        }
      }
      ''';

      final (asOfDate, rates) = parseCoinbaseRatesPayload(
        sample,
        baseCurrency: 'HKD',
        today: DateTime(2026, 12, 8),
      );
      expect(asOfDate, DateTime(2026, 12, 8));
      expect(rates.containsKey('HKD'), isFalse);
      expect(rates.containsKey('XXX'), isFalse);
      // quantizeRate('0.12853470437') = 0.128535; 1 / 0.128535 = 7.779982 (matches Python _invert_rates_map)
      expect(formatRateString(rates['USD']!), '7.779982');
      expect(formatRateString(rates['JPY']!), '0.052000');
    });

    test('parseOpenErApiRatesPayload parses raw decimal tokens without double',
        () {
      // 0.128534704370179948586 has >17 digits; raw string extraction keeps exact Decimal
      const sample = '''
      {
        "result": "success",
        "base_code": "HKD",
        "rates": {
          "HKD": 1,
          "USD": 0.12853470437017995,
          "JPY": 19.23076923076923,
          "TWD": 4.166666666666667,
          "ZZZ": 1.23
        }
      }
      ''';

      final (_, rates) = parseOpenErApiRatesPayload(
        sample,
        baseCurrency: 'HKD',
        today: DateTime(2026, 12, 8),
      );
      expect(rates.containsKey('HKD'), isFalse);
      expect(rates.containsKey('ZZZ'), isFalse);
      expect(formatRateString(rates['USD']!), '7.779982');
      expect(formatRateString(rates['JPY']!), '0.052000');
      expect(formatRateString(rates['TWD']!), '0.240000');
    });

    test('parsers reject invalid JSON and error statuses', () {
      expect(
        () => parseCoinbaseRatesPayload('not json', baseCurrency: 'HKD'),
        throwsA(isA<ValidationError>()),
      );
      expect(
        () => parseOpenErApiRatesPayload(
          '{"result":"error"}',
          baseCurrency: 'HKD',
        ),
        throwsA(isA<ValidationError>()),
      );
    });
  });

  group('Fetcher HTTP error & FallbackFxFetcher behavior', () {
    test('FallbackFxFetcher falls back to secondary when primary fails',
        () async {
      final primary = CoinbaseFxFetcher(
        httpGet: (_, _) async => (statusCode: 503, body: ''),
      );
      final secondary = OpenErApiFetcher(
        httpGet: (_, _) async => (
          statusCode: 200,
          body: '{"result":"success","rates":{"USD":0.1282051282}}',
        ),
      );

      final fallback = FallbackFxFetcher([primary, secondary]);
      final (_, rates) = await fallback.fetchRatesToBase('HKD');
      expect(rates['USD'], Decimal.parse('7.800008'));
    });

    test('FallbackFxFetcher throws ValidationError when all fetchers fail',
        () async {
      final f1 = CoinbaseFxFetcher(
        httpGet: (_, _) async => throw Exception('offline'),
      );
      final f2 = OpenErApiFetcher(
        httpGet: (_, _) async => (statusCode: 500, body: 'err'),
      );

      final fallback = FallbackFxFetcher([f1, f2]);
      await expectLater(
        fallback.fetchRatesToBase('HKD'),
        throwsA(isA<ValidationError>()),
      );
    });
  });
}
