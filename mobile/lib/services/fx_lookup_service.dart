import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';

class FxLookupService {
  FxLookupService(this._db);

  final AppDatabase _db;

  Future<int> seedDefaultExchangeRates({
    String baseCurrency = 'HKD',
    DateTime? asOfDate,
  }) async {
    final normBase = normalizeCurrency(baseCurrency);
    final baseToHkd = defaultHkdRates[normBase];
    if (baseToHkd == null) {
      return 0;
    }

    final now = DateTime.now();
    final targetDate = asOfDate ?? DateTime(now.year, now.month, now.day);

    final existingRows = await (_db.select(_db.exchangeRates)
          ..where((t) => t.toCurrency.equals(normBase)))
        .get();
    final existingFroms = {
      for (final row in existingRows) row.fromCurrency.toUpperCase(),
    };

    var created = 0;
    await _db.batch((batch) {
      for (final entry in defaultHkdRates.entries) {
        final code = entry.key;
        final codeToHkd = entry.value;
        if (code == normBase || existingFroms.contains(code)) {
          continue;
        }
        final derived = normBase == 'HKD'
            ? codeToHkd
            : deriveCrossRate(codeToHkd, baseToHkd);
        batch.insert(
          _db.exchangeRates,
          ExchangeRatesCompanion.insert(
            fromCurrency: code,
            toCurrency: normBase,
            rate: derived,
            asOfDate: targetDate,
            source: const drift.Value('seed'),
          ),
        );
        existingFroms.add(code);
        created++;
      }
    });

    return created;
  }

  Future<Decimal> resolveRate({
    required String fromCurrency,
    required String toCurrency,
    DateTime? asOfDate,
  }) async {
    final normFrom = normalizeCurrency(fromCurrency);
    final normTo = normalizeCurrency(toCurrency);
    if (normFrom == normTo) {
      return oneRate;
    }

    final now = DateTime.now();
    final targetDate = asOfDate ?? DateTime(now.year, now.month, now.day);

    final direct = await _lookupDirectRate(
      fromCurrency: normFrom,
      toCurrency: normTo,
      targetDate: targetDate,
    );
    if (direct != null) {
      return direct;
    }

    final inverse = await _lookupDirectRate(
      fromCurrency: normTo,
      toCurrency: normFrom,
      targetDate: targetDate,
    );
    if (inverse != null) {
      final invRatio = (oneRate / inverse).toDecimal(
        scaleOnInfinitePrecision: 12,
      );
      return quantizeRate(invRatio);
    }

    if (normFrom != 'HKD' && normTo != 'HKD') {
      final fromToHkd = await _lookupDirectRate(
        fromCurrency: normFrom,
        toCurrency: 'HKD',
        targetDate: targetDate,
      );
      final toToHkd = await _lookupDirectRate(
        fromCurrency: normTo,
        toCurrency: 'HKD',
        targetDate: targetDate,
      );
      if (fromToHkd != null && toToHkd != null) {
        return deriveCrossRate(fromToHkd, toToHkd);
      }
    }

    // Fallback to built-in default HKD rates if table wasn't seeded for that currency.
    final fallbackFrom = defaultHkdRates[normFrom];
    final fallbackTo = defaultHkdRates[normTo];
    if (fallbackFrom != null && fallbackTo != null) {
      return deriveCrossRate(fallbackFrom, fallbackTo);
    }

    throw NotFoundError('找不到 $normFrom 兌 $normTo 的匯率快照，請先在設定頁手動新增。');
  }

  Future<Decimal?> _lookupDirectRate({
    required String fromCurrency,
    required String toCurrency,
    required DateTime targetDate,
  }) async {
    final isoDate = IsoDateTextConverter.formatIsoDate(targetDate);
    final onOrBefore = await (_db.select(_db.exchangeRates)
          ..where(
            (t) =>
                t.fromCurrency.equals(fromCurrency) &
                t.toCurrency.equals(toCurrency) &
                t.asOfDate.isSmallerOrEqualValue(isoDate),
          )
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.asOfDate),
            (t) => drift.OrderingTerm.desc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();
    if (onOrBefore != null) {
      return quantizeRate(onOrBefore.rate);
    }

    final earliest = await (_db.select(_db.exchangeRates)
          ..where(
            (t) =>
                t.fromCurrency.equals(fromCurrency) &
                t.toCurrency.equals(toCurrency),
          )
          ..orderBy([
            (t) => drift.OrderingTerm.asc(t.asOfDate),
            (t) => drift.OrderingTerm.asc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();
    return earliest != null ? quantizeRate(earliest.rate) : null;
  }

  /// Ensures [AccountType] / [TransactionType] imports remain aligned across services.
  static AccountType parseAccountType(String raw) => AccountType.fromValue(raw);
}
