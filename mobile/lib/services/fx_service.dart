import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../data/fx_api/fx_fetchers.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';

class ExchangeRateView {
  const ExchangeRateView({
    required this.id,
    required this.fromCurrency,
    required this.toCurrency,
    required this.rate,
    required this.asOfDate,
    required this.source,
    required this.updatedAt,
  });

  final int id;
  final String fromCurrency;
  final String toCurrency;
  final Decimal rate;
  final DateTime asOfDate;
  final String source;
  final DateTime updatedAt;
}

class CurrencyConversionItem {
  const CurrencyConversionItem({
    required this.currency,
    required this.label,
    required this.nameZh,
    required this.rate,
    required this.convertedAmount,
  });

  final String currency;
  final String label;
  final String nameZh;
  final Decimal rate;
  final Decimal convertedAmount;
}

class FxRateMeta {
  const FxRateMeta({
    required this.latestAsOfDate,
    required this.latestSource,
    required this.rateCount,
  });

  final DateTime? latestAsOfDate;
  final String? latestSource;
  final int rateCount;
}

class FxAutoRefreshResult {
  const FxAutoRefreshResult({
    required this.refreshed,
    required this.changed,
    required this.status,
    required this.rateCount,
    required this.latestAsOfDate,
    required this.latestSource,
    required this.message,
  });

  final bool refreshed;
  final bool changed;
  final String status;
  final int rateCount;
  final DateTime? latestAsOfDate;
  final String? latestSource;
  final String message;
}

class FxService {
  FxService(this._db);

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

  Future<ExchangeRateView> upsertExchangeRate({
    required String fromCurrency,
    required String toCurrency,
    required Object rate,
    DateTime? asOfDate,
    String source = 'manual',
  }) async {
    final normFrom = normalizeCurrency(fromCurrency);
    final normTo = normalizeCurrency(toCurrency);

    final Decimal qRate;
    try {
      qRate = quantizeRate(rate);
    } on Object {
      throw const ValidationError('匯率必須為大於 0 的有效數值。');
    }

    if (normFrom == normTo && qRate != oneRate) {
      throw const ValidationError('相同貨幣之間的匯率必須為 1.000000。');
    }

    final cleanedSource = source.trim().isEmpty ? 'manual' : source.trim();
    if (cleanedSource.length > 20) {
      throw const ValidationError('匯率來源標記不可超過 20 個字元。');
    }

    final now = DateTime.now();
    final targetDate = asOfDate != null
        ? DateTime(asOfDate.year, asOfDate.month, asOfDate.day)
        : DateTime(now.year, now.month, now.day);
    final isoDate = IsoDateTextConverter.formatIsoDate(targetDate);

    final existing = await (_db.select(_db.exchangeRates)
          ..where(
            (t) =>
                t.fromCurrency.equals(normFrom) &
                t.toCurrency.equals(normTo) &
                t.asOfDate.equals(isoDate),
          ))
        .getSingleOrNull();

    if (existing != null) {
      await (_db.update(_db.exchangeRates)
            ..where((t) => t.id.equals(existing.id)))
          .write(
        ExchangeRatesCompanion(
          rate: drift.Value(qRate),
          source: drift.Value(cleanedSource),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );
      final refreshed = await (_db.select(_db.exchangeRates)
            ..where((t) => t.id.equals(existing.id)))
          .getSingle();
      return _toView(refreshed);
    }

    final inserted = await _db.into(_db.exchangeRates).insertReturning(
          ExchangeRatesCompanion.insert(
            fromCurrency: normFrom,
            toCurrency: normTo,
            rate: qRate,
            asOfDate: targetDate,
            source: drift.Value(cleanedSource),
          ),
        );
    return _toView(inserted);
  }

  Future<List<ExchangeRateView>> listLatestExchangeRates({
    String toCurrency = 'HKD',
  }) async {
    final normTo = normalizeCurrency(toCurrency);
    final rows = await (_db.select(_db.exchangeRates)
          ..where((t) => t.toCurrency.equals(normTo))
          ..orderBy([
            (t) => drift.OrderingTerm.asc(t.fromCurrency),
            (t) => drift.OrderingTerm.desc(t.asOfDate),
            (t) => drift.OrderingTerm.desc(t.id),
          ]))
        .get();

    final latestByFrom = <String, ExchangeRate>{};
    for (final row in rows) {
      latestByFrom.putIfAbsent(row.fromCurrency, () => row);
    }
    final sortedKeys = latestByFrom.keys.toList()..sort();
    return [for (final key in sortedKeys) _toView(latestByFrom[key]!)];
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

    final fallbackFrom = defaultHkdRates[normFrom];
    final fallbackTo = defaultHkdRates[normTo];
    if (fallbackFrom != null && fallbackTo != null) {
      return deriveCrossRate(fallbackFrom, fallbackTo);
    }

    throw NotFoundError('找不到 $normFrom 兌 $normTo 的匯率快照，請先在設定頁手動新增。');
  }

  Future<List<ExchangeRateView>> refreshExchangeRates({
    String baseCurrency = 'HKD',
    FxRateFetcher? fetcher,
  }) async {
    final normBase = normalizeCurrency(baseCurrency);
    final activeFetcher = fetcher ?? createDefaultFxFetcher();
    final (asOfDate, rates) = await activeFetcher.fetchRatesToBase(normBase);

    await _db.transaction(() async {
      for (final entry in rates.entries) {
        if (normalizeCurrency(entry.key) == normBase) {
          continue;
        }
        await upsertExchangeRate(
          fromCurrency: entry.key,
          toCurrency: normBase,
          rate: entry.value,
          asOfDate: asOfDate,
          source: 'api',
        );
      }
    });

    return listLatestExchangeRates(toCurrency: normBase);
  }

  Future<FxRateMeta> getLatestFxMeta({String toCurrency = 'HKD'}) async {
    final rows = await listLatestExchangeRates(toCurrency: toCurrency);
    if (rows.isEmpty) {
      return const FxRateMeta(
        latestAsOfDate: null,
        latestSource: null,
        rateCount: 0,
      );
    }

    var latestDate = rows.first.asOfDate;
    final sources = <String>{};
    for (final row in rows) {
      if (row.asOfDate.isAfter(latestDate)) {
        latestDate = row.asOfDate;
      }
      sources.add(row.source);
    }

    final String dominantSource;
    if (sources.contains('api')) {
      dominantSource = 'api';
    } else if (sources.contains('manual')) {
      dominantSource = 'manual';
    } else {
      dominantSource = 'seed';
    }

    return FxRateMeta(
      latestAsOfDate: latestDate,
      latestSource: dominantSource,
      rateCount: rows.length,
    );
  }

  Future<List<CurrencyConversionItem>> convertToAllCurrencies({
    required Decimal amount,
    required String fromCurrency,
    String baseCurrency = 'HKD',
    DateTime? asOfDate,
  }) async {
    await seedDefaultExchangeRates(baseCurrency: baseCurrency);
    final qAmount = quantizeMoney(amount);
    if (qAmount < zeroMoney) {
      throw const ValidationError('換算金額不可為負數。');
    }

    final normFrom = normalizeCurrency(fromCurrency);
    if (!supportedCurrencyCodes.contains(normFrom)) {
      throw ValidationError('不支援的貨幣代碼：$normFrom');
    }

    final items = <CurrencyConversionItem>[];
    for (final (code, label) in supportedCurrencies) {
      if (code == normFrom) {
        continue;
      }
      final rate = await resolveRate(
        fromCurrency: normFrom,
        toCurrency: code,
        asOfDate: asOfDate,
      );
      final converted = convertAmount(qAmount, rate);
      final nameZh = label.split(' (').first;
      items.add(
        CurrencyConversionItem(
          currency: code,
          label: label,
          nameZh: nameZh,
          rate: rate,
          convertedAmount: converted,
        ),
      );
    }
    return items;
  }

  Future<FxAutoRefreshResult> autoRefreshExchangeRatesIfStale({
    String baseCurrency = 'HKD',
    FxRateFetcher? fetcher,
    bool force = false,
    int minIntervalSeconds = 300,
    Duration timeout = const Duration(milliseconds: 2500),
    DateTime? nowUtc,
  }) async {
    final normBase = normalizeCurrency(baseCurrency);
    await seedDefaultExchangeRates(baseCurrency: normBase);
    final beforeRows = await listLatestExchangeRates(toCurrency: normBase);
    final beforeRates = {
      for (final row in beforeRows) row.fromCurrency: row.rate,
    };

    if (!force) {
      final apiUpdated = [
        for (final row in beforeRows)
          if (row.source == 'api') row.updatedAt.toUtc(),
      ];
      if (apiUpdated.isNotEmpty) {
        apiUpdated.sort();
        final newestApi = apiUpdated.last;
        final refUtc = (nowUtc ?? DateTime.now()).toUtc();
        final elapsedSeconds = refUtc.difference(newestApi).inSeconds;
        if (elapsedSeconds < minIntervalSeconds) {
          final meta = await getLatestFxMeta(toCurrency: normBase);
          return FxAutoRefreshResult(
            refreshed: false,
            changed: false,
            status: 'fresh',
            rateCount: meta.rateCount,
            latestAsOfDate: meta.latestAsOfDate,
            latestSource: meta.latestSource,
            message: '目前已是最新快取匯率',
          );
        }
      }
    }

    final activeFetcher = fetcher ?? createDefaultFxFetcher(timeout: timeout);
    final List<ExchangeRateView> afterRows;
    try {
      afterRows = await refreshExchangeRates(
        baseCurrency: normBase,
        fetcher: activeFetcher,
      );
    } on ValidationError {
      final meta = await getLatestFxMeta(toCurrency: normBase);
      return FxAutoRefreshResult(
        refreshed: false,
        changed: false,
        status: 'offline_fallback',
        rateCount: meta.rateCount,
        latestAsOfDate: meta.latestAsOfDate,
        latestSource: meta.latestSource,
        message: '離線快取匯率',
      );
    }

    final afterRates = {
      for (final row in afterRows) row.fromCurrency: row.rate,
    };
    final changed = !_mapsEqual(beforeRates, afterRates);
    final meta = await getLatestFxMeta(toCurrency: normBase);
    return FxAutoRefreshResult(
      refreshed: true,
      changed: changed,
      status: 'updated',
      rateCount: meta.rateCount,
      latestAsOfDate: meta.latestAsOfDate,
      latestSource: meta.latestSource,
      message: '已更新即時匯率',
    );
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

  ExchangeRateView _toView(ExchangeRate row) {
    return ExchangeRateView(
      id: row.id,
      fromCurrency: row.fromCurrency,
      toCurrency: row.toCurrency,
      rate: quantizeRate(row.rate),
      asOfDate: row.asOfDate,
      source: row.source,
      updatedAt: row.updatedAt,
    );
  }

  bool _mapsEqual(Map<String, Decimal> a, Map<String, Decimal> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }
}
