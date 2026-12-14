import 'package:decimal/decimal.dart';

/// Zero monetary value quantized to two decimal places (`0.00`).
final Decimal zeroMoney = Decimal.zero;

final RegExp _numericPattern = RegExp(
  r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$',
);

/// Convert a non-float monetary input (`Decimal`, `String`, or `int`) to a
/// 2-decimal-place [Decimal] rounded with `ROUND_HALF_UP` (away from zero).
///
/// Throws [ArgumentError] if [value] is a `double`, `bool`, or unsupported type,
/// and [FormatException] if a `String` cannot be parsed as a finite decimal.
Decimal quantizeMoney(Object value) {
  if (value is double || value is bool) {
    throw ArgumentError(
      'Monetary values must use Decimal, String, or int; double and bool are forbidden.',
    );
  }

  final Decimal parsed;
  if (value is Decimal) {
    parsed = value;
  } else if (value is int) {
    parsed = Decimal.fromInt(value);
  } else if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || !_numericPattern.hasMatch(trimmed)) {
      throw FormatException('Invalid monetary value: "$value"');
    }
    parsed = Decimal.parse(trimmed);
  } else {
    throw ArgumentError(
      'Unsupported monetary type ${value.runtimeType}; expected Decimal, String, or int.',
    );
  }

  // Decimal.round(scale: 2) in package:decimal uses half-away-from-zero
  // (matching Python's decimal.ROUND_HALF_UP).
  final rounded = parsed.round(scale: 2);
  return rounded == Decimal.zero ? Decimal.zero : rounded;
}

/// Format a quantized [Decimal] amount to match `pocketledger.domain.money.format_money`.
String formatMoneyString(Decimal amount) {
  final quantized = quantizeMoney(amount);
  return quantized.toStringAsFixed(2);
}

/// Default masked text displayed when privacy hide-amounts mode is active.
const String privacyMaskText = '••••';

/// Format a [Decimal] monetary amount, returning [privacyMaskText] when [hideAmounts] is true.
String formatDisplayMoney(
  Decimal amount, {
  String currency = 'HKD',
  bool hideAmounts = false,
  String prefix = '',
}) {
  if (hideAmounts) {
    return privacyMaskText;
  }
  return '$prefix${formatMoney(amount, currency: currency)}';
}

/// Format a [Decimal] monetary amount with currency prefix and comma thousands separators.
String formatMoney(Decimal amount, {String currency = 'HKD'}) {
  final quantized = quantizeMoney(amount);
  final upperCurrency = currency.trim().toUpperCase();
  final prefix = upperCurrency == 'HKD' ? r'HK$' : upperCurrency;
  final sign = quantized < Decimal.zero ? '-' : '';
  final absFixed = quantized.abs().toStringAsFixed(2);
  final parts = absFixed.split('.');
  final groupedInt = _groupThousands(parts[0]);
  return '$sign$prefix $groupedInt.${parts[1]}';
}

String _groupThousands(String digits) {
  if (digits.length <= 3) {
    return digits;
  }
  final buffer = StringBuffer();
  final remainder = digits.length % 3;
  var index = 0;
  if (remainder > 0) {
    buffer.write(digits.substring(0, remainder));
    index = remainder;
  }
  while (index < digits.length) {
    if (buffer.isNotEmpty) {
      buffer.write(',');
    }
    buffer.write(digits.substring(index, index + 3));
    index += 3;
  }
  return buffer.toString();
}
