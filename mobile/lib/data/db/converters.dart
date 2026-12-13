import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import '../../domain/fx.dart';
import '../../domain/money.dart';

/// Persist monetary [Decimal] amounts as exact 2-decimal strings (`TEXT`).
class MoneyTextConverter extends TypeConverter<Decimal, String> {
  const MoneyTextConverter();

  @override
  Decimal fromSql(String fromDb) => quantizeMoney(fromDb);

  @override
  String toSql(Decimal value) => formatMoneyString(value);
}

/// Persist 6-decimal FX rate [Decimal] values as exact strings (`TEXT`).
class RateTextConverter extends TypeConverter<Decimal, String> {
  const RateTextConverter();

  @override
  Decimal fromSql(String fromDb) => quantizeRate(fromDb);

  @override
  String toSql(Decimal value) => formatRateString(value);
}

/// Persist calendar dates as `YYYY-MM-DD` strings for deterministic range queries.
class IsoDateTextConverter extends TypeConverter<DateTime, String> {
  const IsoDateTextConverter();

  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  DateTime fromSql(String fromDb) {
    final parts = fromDb.split('-');
    if (parts.length != 3) {
      throw FormatException('Invalid ISO date in SQLite: "$fromDb"');
    }
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  @override
  String toSql(DateTime value) => formatIsoDate(value);
}
