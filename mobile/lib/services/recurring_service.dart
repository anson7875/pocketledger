import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/recurring.dart';
import 'fx_service.dart';

const int _maxCatchupOccurrences = 120;

class RecurringRuleView {
  const RecurringRuleView({
    required this.id,
    required this.name,
    required this.transactionType,
    required this.accountId,
    required this.accountName,
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    required this.currency,
    required this.frequency,
    required this.dayOfMonth,
    required this.weekday,
    required this.nthWeekday,
    required this.scheduleLabel,
    required this.startOn,
    required this.nextRunOn,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final TransactionType transactionType;
  final int accountId;
  final String accountName;
  final int categoryId;
  final String categoryName;
  final Decimal amount;
  final String currency;
  final RecurringFrequency frequency;
  final int? dayOfMonth;
  final int? weekday;
  final int? nthWeekday;
  final String scheduleLabel;
  final DateTime startOn;
  final DateTime nextRunOn;
  final bool isActive;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class RecurringService {
  RecurringService(this._db, this._fxService);

  final AppDatabase _db;
  final FxService _fxService;

  Future<List<RecurringRuleView>> listRecurringRules({int? accountId}) async {
    final query = _db.select(_db.recurringRules)
      ..orderBy([
        (t) => drift.OrderingTerm.desc(t.isActive),
        (t) => drift.OrderingTerm.asc(t.nextRunOn),
        (t) => drift.OrderingTerm.desc(t.id),
      ]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    final rows = await query.get();
    return _hydrateViews(rows);
  }

  Future<RecurringRuleView> getRecurringRule(int ruleId) async {
    final row = await (_db.select(_db.recurringRules)
          ..where((t) => t.id.equals(ruleId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到定期收支規則（ID: $ruleId）。');
    }
    final views = await _hydrateViews([row]);
    return views.first;
  }

  Future<int> processDueRecurringRules({
    DateTime? asOf,
    String baseCurrency = 'HKD',
  }) async {
    final now = DateTime.now();
    final targetDate = asOf != null
        ? DateTime(asOf.year, asOf.month, asOf.day)
        : DateTime(now.year, now.month, now.day);
    final targetIso = IsoDateTextConverter.formatIsoDate(targetDate);

    final dueRules = await (_db.select(_db.recurringRules)
          ..where(
            (t) =>
                t.isActive.equals(true) &
                t.nextRunOn.isSmallerOrEqualValue(targetIso),
          )
          ..orderBy([
            (t) => drift.OrderingTerm.asc(t.nextRunOn),
            (t) => drift.OrderingTerm.asc(t.id),
          ]))
        .get();
    if (dueRules.isEmpty) {
      return 0;
    }

    final accountIds = {for (final r in dueRules) r.accountId};
    final categoryIds = {for (final r in dueRules) r.categoryId};
    final accounts = {
      for (final a in await (_db.select(_db.accounts)
            ..where((t) => t.id.isIn(accountIds)))
          .get())
        a.id: a,
    };
    final categories = {
      for (final c in await (_db.select(_db.categories)
            ..where((t) => t.id.isIn(categoryIds)))
          .get())
        c.id: c,
    };

    final normBase = normalizeCurrency(baseCurrency);
    var createdCount = 0;

    await _db.transaction(() async {
      for (final rule in dueRules) {
        final account = accounts[rule.accountId];
        final category = categories[rule.categoryId];
        if (account == null ||
            account.isArchived ||
            category == null ||
            category.isArchived) {
          continue;
        }

        final freq = RecurringFrequency.fromValue(rule.frequency);
        var currentRun = rule.nextRunOn;
        var steps = 0;

        while (!currentRun.isAfter(targetDate) &&
            steps < _maxCatchupOccurrences) {
          final runIso = IsoDateTextConverter.formatIsoDate(currentRun);
          final existingTx = await (_db.select(_db.transactions)
                ..where(
                  (t) =>
                      t.recurringRuleId.equals(rule.id) &
                      t.occurredOn.equals(runIso),
                )
                ..limit(1))
              .getSingleOrNull();

          if (existingTx == null) {
            final normRuleCur = normalizeCurrency(rule.currency);
            final Decimal fxRate;
            final Decimal baseAmount;
            if (normRuleCur == normBase) {
              fxRate = oneRate;
              baseAmount = rule.amount;
            } else {
              fxRate = await _fxService.resolveRate(
                fromCurrency: normRuleCur,
                toCurrency: normBase,
                asOfDate: currentRun,
              );
              baseAmount = convertAmount(rule.amount, fxRate);
            }

            final noteText =
                rule.name.length > 200 ? rule.name.substring(0, 200) : rule.name;
            await _db.into(_db.transactions).insert(
                  TransactionsCompanion.insert(
                    transactionType: rule.transactionType,
                    accountId: rule.accountId,
                    toAccountId: const drift.Value(null),
                    categoryId: drift.Value(rule.categoryId),
                    amount: rule.amount,
                    currency: drift.Value(rule.currency),
                    fxRate: drift.Value(fxRate),
                    baseAmount: drift.Value(baseAmount),
                    occurredOn: currentRun,
                    note: drift.Value(noteText),
                    recurringRuleId: drift.Value(rule.id),
                  ),
                );
            createdCount++;
          }

          currentRun = nextOccurrenceAfter(
            freq,
            currentRun,
            dayOfMonth: rule.dayOfMonth,
            weekday: rule.weekday,
            nthWeekday: rule.nthWeekday,
          );
          steps++;
        }

        if (steps > 0) {
          await (_db.update(_db.recurringRules)
                ..where((t) => t.id.equals(rule.id)))
              .write(
            RecurringRulesCompanion(
              nextRunOn: drift.Value(currentRun),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
        }
      }
    });

    return createdCount;
  }

  Future<RecurringRuleView> createRecurringRule({
    required String name,
    required TransactionType transactionType,
    required int accountId,
    required int categoryId,
    required Decimal amount,
    required RecurringFrequency frequency,
    int? dayOfMonth,
    int? weekday,
    int? nthWeekday,
    DateTime? startOn,
    bool isActive = true,
    DateTime? autoProcessAsOf,
    String baseCurrency = 'HKD',
  }) async {
    final cleanedName = _normalizeName(name);
    final (account, _, qAmount) = await _validateRuleRefs(
      txType: transactionType,
      accountId: accountId,
      categoryId: categoryId,
      amount: amount,
      checkAccountActive: true,
      checkCategoryActive: true,
    );
    final (normDom, normWd, normNth) = validateScheduleParams(
      frequency,
      dayOfMonth: dayOfMonth,
      weekday: weekday,
      nthWeekday: nthWeekday,
    );

    final now = DateTime.now();
    final effectiveStart = startOn != null
        ? DateTime(startOn.year, startOn.month, startOn.day)
        : DateTime(now.year, now.month, now.day);
    final firstRun = firstOccurrenceOnOrAfter(
      frequency,
      effectiveStart,
      dayOfMonth: normDom,
      weekday: normWd,
      nthWeekday: normNth,
    );

    final inserted = await _db.into(_db.recurringRules).insertReturning(
          RecurringRulesCompanion.insert(
            name: cleanedName,
            transactionType: transactionType.value,
            accountId: account.id,
            categoryId: categoryId,
            amount: qAmount,
            currency: drift.Value(account.currency),
            frequency: frequency.value,
            dayOfMonth: drift.Value(normDom),
            weekday: drift.Value(normWd),
            nthWeekday: drift.Value(normNth),
            startOn: effectiveStart,
            nextRunOn: firstRun,
            isActive: drift.Value(isActive),
          ),
        );

    if (isActive) {
      await processDueRecurringRules(
        asOf: autoProcessAsOf,
        baseCurrency: baseCurrency,
      );
    }

    return getRecurringRule(inserted.id);
  }

  Future<RecurringRuleView> updateRecurringRule(
    int ruleId, {
    String? name,
    TransactionType? transactionType,
    int? accountId,
    int? categoryId,
    Decimal? amount,
    RecurringFrequency? frequency,
    int? dayOfMonth,
    int? weekday,
    int? nthWeekday,
    DateTime? startOn,
    bool? isActive,
    DateTime? autoProcessAsOf,
    String baseCurrency = 'HKD',
  }) async {
    final existing = await (_db.select(_db.recurringRules)
          ..where((t) => t.id.equals(ruleId)))
        .getSingleOrNull();
    if (existing == null) {
      throw NotFoundError('找不到定期收支規則（ID: $ruleId）。');
    }

    final targetName = name != null ? _normalizeName(name) : existing.name;
    final targetType =
        transactionType ?? TransactionType.fromValue(existing.transactionType);
    final targetAccountId = accountId ?? existing.accountId;
    final targetCategoryId = categoryId ?? existing.categoryId;
    final targetAmount = amount ?? existing.amount;
    final targetFreq =
        frequency ?? RecurringFrequency.fromValue(existing.frequency);
    final targetDom = dayOfMonth ?? existing.dayOfMonth;
    final targetWd = weekday ?? existing.weekday;
    final targetNth = nthWeekday ?? existing.nthWeekday;
    final targetStart = startOn != null
        ? DateTime(startOn.year, startOn.month, startOn.day)
        : existing.startOn;

    final (account, _, qAmount) = await _validateRuleRefs(
      txType: targetType,
      accountId: targetAccountId,
      categoryId: targetCategoryId,
      amount: targetAmount,
      checkAccountActive: targetAccountId != existing.accountId,
      checkCategoryActive: targetCategoryId != existing.categoryId,
    );
    final (normDom, normWd, normNth) = validateScheduleParams(
      targetFreq,
      dayOfMonth: targetDom,
      weekday: targetWd,
      nthWeekday: targetNth,
    );

    final scheduleChanged = frequency != null ||
        dayOfMonth != null ||
        weekday != null ||
        nthWeekday != null ||
        startOn != null;
    final nextRun = scheduleChanged
        ? firstOccurrenceOnOrAfter(
            targetFreq,
            targetStart,
            dayOfMonth: normDom,
            weekday: normWd,
            nthWeekday: normNth,
          )
        : existing.nextRunOn;
    final nextActive = isActive ?? existing.isActive;

    await (_db.update(_db.recurringRules)..where((t) => t.id.equals(ruleId)))
        .write(
      RecurringRulesCompanion(
        name: drift.Value(targetName),
        transactionType: drift.Value(targetType.value),
        accountId: drift.Value(account.id),
        currency: drift.Value(account.currency),
        categoryId: drift.Value(targetCategoryId),
        amount: drift.Value(qAmount),
        frequency: drift.Value(targetFreq.value),
        dayOfMonth: drift.Value(normDom),
        weekday: drift.Value(normWd),
        nthWeekday: drift.Value(normNth),
        startOn: drift.Value(targetStart),
        nextRunOn: drift.Value(nextRun),
        isActive: drift.Value(nextActive),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );

    if (nextActive && scheduleChanged) {
      await processDueRecurringRules(
        asOf: autoProcessAsOf,
        baseCurrency: baseCurrency,
      );
    }

    return getRecurringRule(ruleId);
  }

  Future<RecurringRuleView> toggleRecurringRule(
    int ruleId, {
    required bool isActive,
  }) {
    return updateRecurringRule(ruleId, isActive: isActive);
  }

  Future<void> deleteRecurringRule(int ruleId) async {
    final existing = await (_db.select(_db.recurringRules)
          ..where((t) => t.id.equals(ruleId)))
        .getSingleOrNull();
    if (existing == null) {
      throw NotFoundError('找不到定期收支規則（ID: $ruleId）。');
    }
    await (_db.delete(_db.recurringRules)..where((t) => t.id.equals(ruleId)))
        .go();
  }

  Future<(Account, Category, Decimal)> _validateRuleRefs({
    required TransactionType txType,
    required int accountId,
    required int categoryId,
    required Decimal amount,
    required bool checkAccountActive,
    required bool checkCategoryActive,
  }) async {
    if (txType != TransactionType.expense && txType != TransactionType.income) {
      throw const ValidationError('定期重複規則目前僅支援支出與收入。');
    }
    final qAmount = quantizeMoney(amount);
    if (qAmount <= zeroMoney) {
      throw const ValidationError('定期金額必須大於 0。');
    }

    final account = await (_db.select(_db.accounts)
          ..where((t) => t.id.equals(accountId)))
        .getSingleOrNull();
    if (account == null) {
      throw NotFoundError('找不到帳戶（ID: $accountId）。');
    }
    if (checkAccountActive && account.isArchived) {
      throw const ValidationError('已封存的帳戶無法建立定期規則。');
    }

    final category = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(categoryId)))
        .getSingleOrNull();
    if (category == null) {
      throw NotFoundError('找不到分類（ID: $categoryId）。');
    }
    if (checkCategoryActive && category.isArchived) {
      throw const ValidationError('已封存的分類無法用於定期規則。');
    }
    if (category.categoryType != txType.value) {
      throw const ValidationError('分類類型與定期收支類型不相符。');
    }
    return (account, category, qAmount);
  }

  Future<List<RecurringRuleView>> _hydrateViews(
    List<RecurringRule> rows,
  ) async {
    if (rows.isEmpty) {
      return const [];
    }
    final accountIds = {for (final r in rows) r.accountId};
    final categoryIds = {for (final r in rows) r.categoryId};
    final accountNames = {
      for (final a in await (_db.select(_db.accounts)
            ..where((t) => t.id.isIn(accountIds)))
          .get())
        a.id: a.name,
    };
    final categoryNames = {
      for (final c in await (_db.select(_db.categories)
            ..where((t) => t.id.isIn(categoryIds)))
          .get())
        c.id: c.name,
    };

    return [
      for (final r in rows)
        () {
          final freq = RecurringFrequency.fromValue(r.frequency);
          return RecurringRuleView(
            id: r.id,
            name: r.name,
            transactionType: TransactionType.fromValue(r.transactionType),
            accountId: r.accountId,
            accountName: accountNames[r.accountId] ?? '',
            categoryId: r.categoryId,
            categoryName: categoryNames[r.categoryId] ?? '',
            amount: r.amount,
            currency: r.currency,
            frequency: freq,
            dayOfMonth: r.dayOfMonth,
            weekday: r.weekday,
            nthWeekday: r.nthWeekday,
            scheduleLabel: formatScheduleLabel(
              freq,
              dayOfMonth: r.dayOfMonth,
              weekday: r.weekday,
              nthWeekday: r.nthWeekday,
            ),
            startOn: r.startOn,
            nextRunOn: r.nextRunOn,
            isActive: r.isActive,
            createdAt: r.createdAt,
            updatedAt: r.updatedAt,
          );
        }(),
    ];
  }

  String _normalizeName(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('定期項目名稱不可為空。');
    }
    if (cleaned.length > 120) {
      throw const ValidationError('定期項目名稱不可超過 120 個字元。');
    }
    return cleaned;
  }
}
