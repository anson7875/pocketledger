import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../domain/analytics.dart';
import '../domain/balances.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/overview.dart';
import 'fx_service.dart';

class AnalyticsService {
  AnalyticsService(this._db, this._fxService);

  final AppDatabase _db;
  final FxService _fxService;

  Future<AnalyticsOverview> getAnalyticsOverview({
    int months = 6,
    String baseCurrency = 'HKD',
    DateTime? today,
  }) async {
    final resolvedMonths = parseMonthsRange(months);
    final normBase = normalizeCurrency(baseCurrency);
    final monthTuples = recentMonthKeys(resolvedMonths, today: today);
    final (firstStart, _) =
        monthDateRange(monthTuples.first.$1, monthTuples.first.$2);
    final (_, lastEnd) =
        monthDateRange(monthTuples.last.$1, monthTuples.last.$2);
    final firstStartIso = IsoDateTextConverter.formatIsoDate(firstStart);
    final lastEndIso = IsoDateTextConverter.formatIsoDate(lastEnd);

    final activeAccounts = await (_db.select(_db.accounts)
          ..where((t) => t.isArchived.equals(false))
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();

    final txRows = await (_db.select(_db.transactions)
          ..where((t) => t.occurredOn.isSmallerOrEqualValue(lastEndIso))
          ..orderBy([
            (t) => drift.OrderingTerm.asc(t.occurredOn),
            (t) => drift.OrderingTerm.asc(t.id),
          ]))
        .get();

    final flows = <int, (Decimal inflows, Decimal outflows)>{};
    var txIdx = 0;
    final numTxs = txRows.length;
    final rawNetWorthPoints = <(String, Decimal, Decimal)>[];
    final finalCurrencyBuckets =
        <String, (Decimal nat, Decimal base, Decimal ast, Decimal liab, int cnt)>{};
    final lastMonthIdx = monthTuples.length - 1;

    for (var idx = 0; idx < monthTuples.length; idx++) {
      final (year, monthNum) = monthTuples[idx];
      final monthKey = formatMonthKey(year, monthNum);
      final (_, monthEnd) = monthDateRange(year, monthNum);

      while (txIdx < numTxs && !txRows[txIdx].occurredOn.isAfter(monthEnd)) {
        _applyTxToFlows(flows, txRows[txIdx]);
        txIdx++;
      }

      var monthAssets = zeroMoney;
      var monthLiabilities = zeroMoney;
      for (final acct in activeAccounts) {
        final (inflows, outflows) = flows[acct.id] ?? (zeroMoney, zeroMoney);
        final nativeBalance = calculateAccountBalance(
          acct.initialBalance,
          inflows: inflows,
          outflows: outflows,
        );
        final acctCur = normalizeCurrency(acct.currency);
        final baseVal = await _convertAsOf(
          nativeBalance,
          acctCur,
          normBase,
          monthEnd,
        );
        final assetPart = baseVal >= zeroMoney ? baseVal : zeroMoney;
        final liabilityPart = baseVal < zeroMoney ? baseVal.abs() : zeroMoney;
        monthAssets += assetPart;
        monthLiabilities += liabilityPart;

        if (idx == lastMonthIdx) {
          final prev = finalCurrencyBuckets[acctCur] ??
              (zeroMoney, zeroMoney, zeroMoney, zeroMoney, 0);
          finalCurrencyBuckets[acctCur] = (
            prev.$1 + nativeBalance,
            prev.$2 + baseVal,
            prev.$3 + assetPart,
            prev.$4 + liabilityPart,
            prev.$5 + 1,
          );
        }
      }

      rawNetWorthPoints.add(
        (monthKey, quantizeMoney(monthAssets), quantizeMoney(monthLiabilities)),
      );
    }

    final currencyBreakdown = [
      for (final entry in finalCurrencyBuckets.entries)
        CurrencyHolding(
          currency: entry.key,
          nativeBalance: quantizeMoney(entry.value.$1),
          baseBalance: quantizeMoney(entry.value.$2),
          assetsBase: quantizeMoney(entry.value.$3),
          liabilitiesBase: quantizeMoney(entry.value.$4),
          accountCount: entry.value.$5,
        ),
    ]..sort((a, b) {
        final aNotBase = a.currency != normBase ? 1 : 0;
        final bNotBase = b.currency != normBase ? 1 : 0;
        if (aNotBase != bNotBase) {
          return aNotBase.compareTo(bNotBase);
        }
        final byAbsDesc = b.baseBalance.abs().compareTo(a.baseBalance.abs());
        if (byAbsDesc != 0) {
          return byAbsDesc;
        }
        return a.currency.compareTo(b.currency);
      });

    final netWorthTrend = buildNetWorthTrend(
      normBase,
      resolvedMonths,
      rawNetWorthPoints,
      currencyBreakdown,
    );

    final monthlyTotals = <String, (Decimal inc, Decimal exp)>{
      for (final (y, m) in monthTuples)
        formatMonthKey(y, m): (zeroMoney, zeroMoney),
    };

    final cashflowRows = await (_db.select(_db.transactions)
          ..where(
            (t) =>
                t.occurredOn.isBiggerOrEqualValue(firstStartIso) &
                t.occurredOn.isSmallerOrEqualValue(lastEndIso) &
                t.transactionType.isIn([
                  TransactionType.income.value,
                  TransactionType.expense.value,
                ]),
          ))
        .get();

    for (final tx in cashflowRows) {
      final monthKey = formatMonthKey(tx.occurredOn.year, tx.occurredOn.month);
      final bucket = monthlyTotals[monthKey];
      if (bucket == null) {
        continue;
      }
      final resolvedAmt = _txBaseAmount(tx);
      if (tx.transactionType == TransactionType.income.value) {
        monthlyTotals[monthKey] = (bucket.$1 + resolvedAmt, bucket.$2);
      } else if (tx.transactionType == TransactionType.expense.value) {
        monthlyTotals[monthKey] = (bucket.$1, bucket.$2 + resolvedAmt);
      }
    }

    final rawComparison = [
      for (final (y, m) in monthTuples)
        () {
          final key = formatMonthKey(y, m);
          final vals = monthlyTotals[key]!;
          return (key, vals.$1, vals.$2);
        }(),
    ];

    final comparison = buildMonthlyComparison(
      normBase,
      resolvedMonths,
      rawComparison,
    );

    return AnalyticsOverview(
      currency: normBase,
      months: resolvedMonths,
      netWorth: netWorthTrend,
      monthlyComparison: comparison,
    );
  }

  Future<AnnualSummary> getAnnualSummary({
    int? year,
    String baseCurrency = 'HKD',
    DateTime? today,
  }) async {
    final targetYear = parseYearParam(year, today: today);
    final normBase = normalizeCurrency(baseCurrency);
    final startIso = IsoDateTextConverter.formatIsoDate(DateTime(targetYear, 1, 1));
    final endIso = IsoDateTextConverter.formatIsoDate(DateTime(targetYear, 12, 31));

    final monthKeys = [
      for (var m = 1; m <= 12; m++) formatMonthKey(targetYear, m),
    ];
    final monthlyBuckets = <String, (Decimal inc, Decimal exp)>{
      for (final key in monthKeys) key: (zeroMoney, zeroMoney),
    };

    final catNames = {
      for (final c in await _db.select(_db.categories).get()) c.id: c.name,
    };

    final rows = await (_db.select(_db.transactions)
          ..where(
            (t) =>
                t.occurredOn.isBiggerOrEqualValue(startIso) &
                t.occurredOn.isSmallerOrEqualValue(endIso) &
                t.transactionType.isIn([
                  TransactionType.income.value,
                  TransactionType.expense.value,
                ]),
          ))
        .get();

    final categoryExpenses = <CategoryBreakdownInput>[];
    for (final tx in rows) {
      final monthKey = formatMonthKey(tx.occurredOn.year, tx.occurredOn.month);
      final bucket = monthlyBuckets[monthKey];
      if (bucket == null) {
        continue;
      }
      final resolvedAmt = _txBaseAmount(tx);
      if (tx.transactionType == TransactionType.income.value) {
        monthlyBuckets[monthKey] = (bucket.$1 + resolvedAmt, bucket.$2);
      } else if (tx.transactionType == TransactionType.expense.value) {
        monthlyBuckets[monthKey] = (bucket.$1, bucket.$2 + resolvedAmt);
        if (tx.categoryId != null) {
          categoryExpenses.add(
            CategoryBreakdownInput(
              categoryId: tx.categoryId!,
              categoryName: catNames[tx.categoryId!] ?? '其他',
              amount: resolvedAmt,
            ),
          );
        }
      }
    }

    final monthlyRaw = [
      for (final key in monthKeys)
        (key, monthlyBuckets[key]!.$1, monthlyBuckets[key]!.$2),
    ];
    return buildAnnualSummary(targetYear, normBase, monthlyRaw, categoryExpenses);
  }

  Future<Decimal> _convertAsOf(
    Decimal amount,
    String currency,
    String baseCurrency,
    DateTime asOfDate,
  ) async {
    final qAmount = quantizeMoney(amount);
    final normCur = normalizeCurrency(currency);
    final normBase = normalizeCurrency(baseCurrency);
    if (qAmount == zeroMoney || normCur == normBase) {
      return qAmount;
    }
    try {
      final rate = await _fxService.resolveRate(
        fromCurrency: normCur,
        toCurrency: normBase,
        asOfDate: asOfDate,
      );
      return convertAmount(qAmount, rate);
    } on NotFoundError {
      return qAmount;
    }
  }

  Decimal _txBaseAmount(Transaction tx) {
    return tx.baseAmount != null
        ? quantizeMoney(tx.baseAmount!)
        : quantizeMoney(tx.amount);
  }

  void _applyTxToFlows(
    Map<int, (Decimal inflows, Decimal outflows)> flows,
    Transaction tx,
  ) {
    final amt = quantizeMoney(tx.amount);
    final cur = flows[tx.accountId] ?? (zeroMoney, zeroMoney);
    if (tx.transactionType == TransactionType.income.value) {
      flows[tx.accountId] = (cur.$1 + amt, cur.$2);
    } else if (tx.transactionType == TransactionType.expense.value) {
      flows[tx.accountId] = (cur.$1, cur.$2 + amt);
    } else if (tx.transactionType == TransactionType.transfer.value) {
      flows[tx.accountId] = (cur.$1, cur.$2 + amt);
      if (tx.toAccountId != null) {
        final toId = tx.toAccountId!;
        final toCur = flows[toId] ?? (zeroMoney, zeroMoney);
        final credited = tx.toAmount != null ? quantizeMoney(tx.toAmount!) : amt;
        flows[toId] = (toCur.$1 + credited, toCur.$2);
      }
    }
  }
}
