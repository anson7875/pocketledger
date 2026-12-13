import 'package:decimal/decimal.dart';

import 'errors.dart';
import 'money.dart';

/// Unit exchange rate (`1.000000`).
final Decimal oneRate = Decimal.one;

final RegExp _ratePattern = RegExp(
  r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$',
);
final RegExp _asciiAlpha3 = RegExp(r'^[A-Z]{3}$');

const List<(String code, String label)> supportedCurrencies = [
  ('HKD', '港幣 (HKD)'),
  ('USD', '美元 (USD)'),
  ('JPY', '日圓 (JPY)'),
  ('CNY', '人民幣 (CNY)'),
  ('TWD', '新台幣 (TWD)'),
  ('GBP', '英鎊 (GBP)'),
  ('EUR', '歐元 (EUR)'),
  ('SGD', '新加坡元 (SGD)'),
  ('AUD', '澳元 (AUD)'),
  ('CAD', '加元 (CAD)'),
  ('KRW', '韓元 (KRW)'),
];

final Set<String> supportedCurrencyCodes = {
  for (final (code, _) in supportedCurrencies) code,
};

/// Offline fallback seed rates: 1 unit of foreign currency = X HKD.
final Map<String, Decimal> defaultHkdRates = {
  'HKD': Decimal.parse('1.000000'),
  'USD': Decimal.parse('7.780000'),
  'JPY': Decimal.parse('0.052000'),
  'CNY': Decimal.parse('1.080000'),
  'TWD': Decimal.parse('0.240000'),
  'GBP': Decimal.parse('9.850000'),
  'EUR': Decimal.parse('8.400000'),
  'SGD': Decimal.parse('5.800000'),
  'AUD': Decimal.parse('5.050000'),
  'CAD': Decimal.parse('5.550000'),
  'KRW': Decimal.parse('0.005600'),
};

/// Normalize and validate an ISO 4127 3-letter currency code.
String normalizeCurrency(String code) {
  final cleaned = code.trim().toUpperCase();
  if (!_asciiAlpha3.hasMatch(cleaned)) {
    throw const ValidationError('貨幣代碼必須為 3 位英文字母（例如 HKD、USD、JPY）。');
  }
  return cleaned;
}

/// Convert a non-float FX rate input into a positive 6-decimal-place [Decimal].
Decimal quantizeRate(Object value) {
  if (value is double || value is bool) {
    throw ArgumentError(
      'Exchange rates must use Decimal, String, or int; double and bool are forbidden.',
    );
  }

  final Decimal parsed;
  if (value is Decimal) {
    parsed = value;
  } else if (value is int) {
    parsed = Decimal.fromInt(value);
  } else if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || !_ratePattern.hasMatch(trimmed)) {
      throw FormatException('Invalid exchange rate value: "$value"');
    }
    parsed = Decimal.parse(trimmed);
  } else {
    throw ArgumentError(
      'Unsupported exchange rate type ${value.runtimeType}; expected Decimal, String, or int.',
    );
  }

  final quantized = parsed.round(scale: 6);
  if (quantized <= Decimal.zero) {
    throw RangeError('Exchange rate must be positive: $value');
  }
  return quantized;
}

/// Format a quantized 6-decimal FX rate string.
String formatRateString(Decimal rate) => quantizeRate(rate).toStringAsFixed(6);

/// Convert an exact [Decimal] monetary amount using a 6-decimal FX rate.
Decimal convertAmount(Decimal amount, Decimal rate) {
  final qAmount = quantizeMoney(amount);
  final qRate = quantizeRate(rate);
  return quantizeMoney(qAmount * qRate);
}

/// Derive `1 fromCurrency -> toCurrency` via rates expressed against a shared base.
Decimal deriveCrossRate(Decimal fromToBase, Decimal toToBase) {
  final qFrom = quantizeRate(fromToBase);
  final qTo = quantizeRate(toToBase);
  final quotient = (qFrom / qTo).toDecimal(scaleOnInfinitePrecision: 12);
  return quantizeRate(quotient);
}
