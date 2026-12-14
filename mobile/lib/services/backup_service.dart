import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/shared_group.dart';
import 'budget_service.dart';
import 'settings_service.dart';

const int backupSchemaVersion = 1;

const List<String> _requiredBackupKeys = [
  'categories',
  'accounts',
  'split_groups',
  'group_members',
  'group_expenses',
  'expense_splits',
  'settlement_records',
  'transactions',
];

class BackupRestoreSummary {
  const BackupRestoreSummary({
    required this.categoriesRestored,
    required this.accountsRestored,
    required this.transactionsRestored,
    required this.groupsRestored,
    required this.groupExpensesRestored,
    required this.settlementsRestored,
    this.recurringRulesRestored = 0,
    this.merchantRulesRestored = 0,
    this.exchangeRatesRestored = 0,
    this.restoredCurrency,
  });

  final int categoriesRestored;
  final int accountsRestored;
  final int transactionsRestored;
  final int groupsRestored;
  final int groupExpensesRestored;
  final int settlementsRestored;
  final int recurringRulesRestored;
  final int merchantRulesRestored;
  final int exchangeRatesRestored;
  final String? restoredCurrency;
}

class _ParsedBackup {
  _ParsedBackup({
    required this.categories,
    required this.accounts,
    required this.groups,
    required this.members,
    required this.expenses,
    required this.splits,
    required this.settlements,
    required this.recurringRules,
    required this.merchantRules,
    required this.exchangeRates,
    required this.transactions,
    required this.hasMonthlyBudgetKey,
    required this.monthlyBudget,
    required this.currency,
  });

  final List<(int oldId, CategoriesCompanion row)> categories;
  final List<(int oldId, AccountsCompanion row)> accounts;
  final List<(int oldId, SplitGroupsCompanion row)> groups;
  final List<(int oldId, int oldGid, String name, bool isSelf)> members;
  final List<
      (
        int oldId,
        int oldGid,
        int oldPayer,
        String desc,
        Decimal total,
        String currency,
        Decimal fxRate,
        Decimal groupAmount,
        SplitMode splitMode,
        RoundingMode roundingMode,
        DateTime occurredOn,
      )> expenses;
  final List<
      (
        int oldEid,
        int oldMid,
        Decimal amount,
        Decimal? weight,
        Decimal? originalShareAmount,
      )> splits;
  final List<
      (
        int oldGid,
        int oldFrom,
        int oldTo,
        Decimal amount,
        String currency,
        DateTime settledOn,
        String note,
      )> settlements;
  final List<
      (
        int oldId,
        int oldAcc,
        int oldCat,
        String name,
        TransactionType txType,
        Decimal amount,
        String currency,
        RecurringFrequency freq,
        int? dom,
        int? wd,
        int? nth,
        DateTime startOn,
        DateTime nextRunOn,
        bool isActive,
      )> recurringRules;
  final List<(int oldCatId, String keyword, int priority, bool isSystem)>
      merchantRules;
  final List<ExchangeRatesCompanion> exchangeRates;
  final List<
      (
        int oldAcc,
        int? oldToAcc,
        int? oldCat,
        int? oldSrcExp,
        int? oldRrId,
        TransactionType txType,
        Decimal amount,
        String currency,
        Decimal fxRate,
        Decimal? baseAmount,
        Decimal? toAmount,
        DateTime occurredOn,
        String note,
        String? receiptFp,
      )> transactions;
  final bool hasMonthlyBudgetKey;
  final Decimal? monthlyBudget;
  final String? currency;
}

class BackupService {
  BackupService(this._db);

  final AppDatabase _db;

  Future<Map<String, Object?>> exportBackupPayload({
    String currency = 'HKD',
  }) async {
    final categories = await (_db.select(_db.categories)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final accounts = await (_db.select(_db.accounts)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final groups = await (_db.select(_db.splitGroups)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final members = await (_db.select(_db.groupMembers)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final expenses = await (_db.select(_db.groupExpenses)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final splits = await (_db.select(_db.expenseSplits)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final settlements = await (_db.select(_db.settlementRecords)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final recurringRules = await (_db.select(_db.recurringRules)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final merchantRules = await (_db.select(_db.merchantCategoryRules)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final exchangeRates = await (_db.select(_db.exchangeRates)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final transactions = await (_db.select(_db.transactions)
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();

    final budgetRow = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(BudgetService.monthlyBudgetKey)))
        .getSingleOrNull();
    final Decimal? monthlyBudget =
        (budgetRow != null && budgetRow.value.trim().isNotEmpty)
            ? quantizeMoney(budgetRow.value)
            : null;

    return {
      'schema_version': backupSchemaVersion,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'currency': normalizeCurrency(
        currency.trim().isEmpty ? 'HKD' : currency,
      ),
      'monthly_budget':
          monthlyBudget != null ? formatMoneyString(monthlyBudget) : null,
      'categories': [
        for (final c in categories)
          {
            'id': c.id,
            'name': c.name,
            'category_type': c.categoryType,
            'is_system': c.isSystem,
            'is_archived': c.isArchived,
          },
      ],
      'accounts': [
        for (final a in accounts)
          {
            'id': a.id,
            'name': a.name,
            'account_type': a.accountType,
            'currency': a.currency,
            'initial_balance': formatMoneyString(a.initialBalance),
            'is_default': a.isDefault,
            'is_archived': a.isArchived,
          },
      ],
      'split_groups': [
        for (final g in groups)
          {
            'id': g.id,
            'name': g.name,
            'currency': g.currency,
          },
      ],
      'group_members': [
        for (final m in members)
          {
            'id': m.id,
            'group_id': m.groupId,
            'name': m.name,
            'is_self': m.isSelf,
          },
      ],
      'group_expenses': [
        for (final e in expenses)
          {
            'id': e.id,
            'group_id': e.groupId,
            'payer_member_id': e.payerMemberId,
            'description': e.description,
            'total_amount': formatMoneyString(e.totalAmount),
            'currency': e.currency,
            'fx_rate': formatRateString(e.fxRate),
            'group_amount': formatMoneyString(e.groupAmount ?? e.totalAmount),
            'split_mode': e.splitMode,
            'rounding_mode': e.roundingMode,
            'occurred_on': IsoDateTextConverter.formatIsoDate(e.occurredOn),
          },
      ],
      'expense_splits': [
        for (final s in splits)
          {
            'group_expense_id': s.groupExpenseId,
            'member_id': s.memberId,
            'share_amount': formatMoneyString(s.shareAmount),
            'share_weight': s.shareWeight != null
                ? formatMoneyString(s.shareWeight!)
                : null,
            'original_share_amount': s.originalShareAmount != null
                ? formatMoneyString(s.originalShareAmount!)
                : null,
          },
      ],
      'settlement_records': [
        for (final r in settlements)
          {
            'group_id': r.groupId,
            'from_member_id': r.fromMemberId,
            'to_member_id': r.toMemberId,
            'amount': formatMoneyString(r.amount),
            'currency': r.currency,
            'settled_on': IsoDateTextConverter.formatIsoDate(r.settledOn),
            'note': r.note,
          },
      ],
      'recurring_rules': [
        for (final rr in recurringRules)
          {
            'id': rr.id,
            'name': rr.name,
            'transaction_type': rr.transactionType,
            'account_id': rr.accountId,
            'category_id': rr.categoryId,
            'amount': formatMoneyString(rr.amount),
            'currency': rr.currency,
            'frequency': rr.frequency,
            'day_of_month': rr.dayOfMonth,
            'weekday': rr.weekday,
            'nth_weekday': rr.nthWeekday,
            'start_on': IsoDateTextConverter.formatIsoDate(rr.startOn),
            'next_run_on': IsoDateTextConverter.formatIsoDate(rr.nextRunOn),
            'is_active': rr.isActive,
          },
      ],
      'merchant_category_rules': [
        for (final mr in merchantRules)
          {
            'keyword': mr.keyword,
            'category_id': mr.categoryId,
            'priority': mr.priority,
            'is_system': mr.isSystem,
          },
      ],
      'exchange_rates': [
        for (final er in exchangeRates)
          {
            'from_currency': er.fromCurrency,
            'to_currency': er.toCurrency,
            'rate': formatRateString(er.rate),
            'as_of_date': IsoDateTextConverter.formatIsoDate(er.asOfDate),
            'source': er.source,
          },
      ],
      'transactions': [
        for (final t in transactions)
          {
            'transaction_type': t.transactionType,
            'account_id': t.accountId,
            'to_account_id': t.toAccountId,
            'category_id': t.categoryId,
            'amount': formatMoneyString(t.amount),
            'currency': t.currency,
            'fx_rate': formatRateString(t.fxRate),
            'base_amount':
                t.baseAmount != null ? formatMoneyString(t.baseAmount!) : null,
            'to_amount':
                t.toAmount != null ? formatMoneyString(t.toAmount!) : null,
            'occurred_on': IsoDateTextConverter.formatIsoDate(t.occurredOn),
            'note': t.note,
            'source_group_expense_id': t.sourceGroupExpenseId,
            'recurring_rule_id': t.recurringRuleId,
            'receipt_fingerprint': t.receiptFingerprint,
          },
      ],
    };
  }

  Future<String> exportBackupJson({String currency = 'HKD'}) async {
    final payload = await exportBackupPayload(currency: currency);
    return '${const JsonEncoder.withIndent('  ').convert(payload)}\n';
  }

  Future<BackupRestoreSummary> restoreBackupJson(String rawJson) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (exc) {
      throw ValidationError('備份 JSON 無法解析：${exc.message}');
    }
    return restoreBackupPayload(decoded);
  }

  Future<BackupRestoreSummary> restoreBackupPayload(Object? payload) async {
    final parsed = _validateAndParsePayload(payload);

    await _db.transaction(() async {
      await _db.delete(_db.transactions).go();
      await _db.delete(_db.subscribedSharedGroups).go();
      await _db.delete(_db.groupShareLinks).go();
      await _db.delete(_db.recurringRules).go();
      await _db.delete(_db.merchantCategoryRules).go();
      await _db.delete(_db.exchangeRates).go();
      await _db.delete(_db.settlementRecords).go();
      await _db.delete(_db.expenseSplits).go();
      await _db.delete(_db.groupExpenses).go();
      await _db.delete(_db.groupMembers).go();
      await _db.delete(_db.splitGroups).go();
      await _db.delete(_db.accounts).go();
      await _db.delete(_db.categories).go();

      final catMap = <int, int>{};
      for (final (oldId, companion) in parsed.categories) {
        final inserted =
            await _db.into(_db.categories).insertReturning(companion);
        catMap[oldId] = inserted.id;
      }

      final accMap = <int, int>{};
      for (final (oldId, companion) in parsed.accounts) {
        final inserted =
            await _db.into(_db.accounts).insertReturning(companion);
        accMap[oldId] = inserted.id;
      }

      final grpMap = <int, int>{};
      for (final (oldId, companion) in parsed.groups) {
        final inserted =
            await _db.into(_db.splitGroups).insertReturning(companion);
        grpMap[oldId] = inserted.id;
      }

      final memMap = <int, int>{};
      for (final (oldId, oldGid, name, isSelf) in parsed.members) {
        final inserted = await _db.into(_db.groupMembers).insertReturning(
              GroupMembersCompanion.insert(
                groupId: grpMap[oldGid]!,
                name: name,
                isSelf: drift.Value(isSelf),
              ),
            );
        memMap[oldId] = inserted.id;
      }

      final expMap = <int, int>{};
      for (final (
            oldId,
            oldGid,
            oldPayer,
            desc,
            total,
            cur,
            fxRate,
            groupAmt,
            splitMode,
            roundingMode,
            occurredOn,
          ) in parsed.expenses) {
        final inserted = await _db.into(_db.groupExpenses).insertReturning(
              GroupExpensesCompanion.insert(
                groupId: grpMap[oldGid]!,
                payerMemberId: memMap[oldPayer]!,
                description: desc,
                totalAmount: total,
                currency: drift.Value(cur),
                fxRate: drift.Value(fxRate),
                groupAmount: drift.Value(groupAmt),
                splitMode: splitMode.value,
                roundingMode: drift.Value(roundingMode.value),
                occurredOn: occurredOn,
                syncUuid: drift.Value(generateUuidV4()),
              ),
            );
        expMap[oldId] = inserted.id;
      }

      for (final (oldEid, oldMid, amt, weight, origShare) in parsed.splits) {
        await _db.into(_db.expenseSplits).insert(
              ExpenseSplitsCompanion.insert(
                groupExpenseId: expMap[oldEid]!,
                memberId: memMap[oldMid]!,
                shareAmount: amt,
                shareWeight: drift.Value(weight),
                originalShareAmount: drift.Value(origShare),
              ),
            );
      }

      for (final (oldGid, oldFrom, oldTo, amt, cur, settledOn, note)
          in parsed.settlements) {
        await _db.into(_db.settlementRecords).insert(
              SettlementRecordsCompanion.insert(
                groupId: grpMap[oldGid]!,
                fromMemberId: memMap[oldFrom]!,
                toMemberId: memMap[oldTo]!,
                amount: amt,
                currency: drift.Value(cur),
                settledOn: settledOn,
                note: drift.Value(note),
              ),
            );
      }

      final rrMap = <int, int>{};
      for (final (
            oldId,
            oldAcc,
            oldCat,
            name,
            txType,
            amt,
            cur,
            freq,
            dom,
            wd,
            nth,
            startOn,
            nextRunOn,
            isActive,
          ) in parsed.recurringRules) {
        final inserted = await _db.into(_db.recurringRules).insertReturning(
              RecurringRulesCompanion.insert(
                name: name,
                transactionType: txType.value,
                accountId: accMap[oldAcc]!,
                categoryId: catMap[oldCat]!,
                amount: amt,
                currency: drift.Value(cur),
                frequency: freq.value,
                dayOfMonth: drift.Value(dom),
                weekday: drift.Value(wd),
                nthWeekday: drift.Value(nth),
                startOn: startOn,
                nextRunOn: nextRunOn,
                isActive: drift.Value(isActive),
              ),
            );
        rrMap[oldId] = inserted.id;
      }

      for (final (oldCatId, keyword, priority, isSystem)
          in parsed.merchantRules) {
        await _db.into(_db.merchantCategoryRules).insert(
              MerchantCategoryRulesCompanion.insert(
                keyword: keyword,
                categoryId: catMap[oldCatId]!,
                priority: drift.Value(priority),
                isSystem: drift.Value(isSystem),
              ),
            );
      }

      for (final erCompanion in parsed.exchangeRates) {
        await _db.into(_db.exchangeRates).insert(erCompanion);
      }

      for (final (
            oldAcc,
            oldToAcc,
            oldCat,
            oldSrcExp,
            oldRrId,
            txType,
            amt,
            cur,
            fxRate,
            baseAmt,
            toAmt,
            occurredOn,
            note,
            receiptFp,
          ) in parsed.transactions) {
        await _db.into(_db.transactions).insert(
              TransactionsCompanion.insert(
                transactionType: txType.value,
                accountId: accMap[oldAcc]!,
                toAccountId:
                    drift.Value(oldToAcc != null ? accMap[oldToAcc] : null),
                categoryId: drift.Value(oldCat != null ? catMap[oldCat] : null),
                amount: amt,
                currency: drift.Value(cur),
                fxRate: drift.Value(fxRate),
                baseAmount: drift.Value(baseAmt),
                toAmount: drift.Value(toAmt),
                occurredOn: occurredOn,
                note: drift.Value(note),
                sourceGroupExpenseId:
                    drift.Value(oldSrcExp != null ? expMap[oldSrcExp] : null),
                recurringRuleId:
                    drift.Value(oldRrId != null ? rrMap[oldRrId] : null),
                receiptFingerprint: drift.Value(receiptFp),
              ),
            );
      }

      if (parsed.hasMonthlyBudgetKey) {
        await (_db.delete(_db.appSettings)
              ..where((t) => t.key.equals(BudgetService.monthlyBudgetKey)))
            .go();
        if (parsed.monthlyBudget != null) {
          await _db.into(_db.appSettings).insert(
                AppSettingsCompanion.insert(
                  key: BudgetService.monthlyBudgetKey,
                  value: formatMoneyString(parsed.monthlyBudget!),
                ),
              );
        }
      }

      if (parsed.currency != null) {
        await _db.into(_db.appSettings).insertOnConflictUpdate(
              AppSettingsCompanion.insert(
                key: SettingsService.defaultCurrencyKey,
                value: parsed.currency!,
                updatedAt: drift.Value(DateTime.now().toUtc()),
              ),
            );
      }
    });

    return BackupRestoreSummary(
      categoriesRestored: parsed.categories.length,
      accountsRestored: parsed.accounts.length,
      transactionsRestored: parsed.transactions.length,
      groupsRestored: parsed.groups.length,
      groupExpensesRestored: parsed.expenses.length,
      settlementsRestored: parsed.settlements.length,
      recurringRulesRestored: parsed.recurringRules.length,
      merchantRulesRestored: parsed.merchantRules.length,
      exchangeRatesRestored: parsed.exchangeRates.length,
      restoredCurrency: parsed.currency,
    );
  }

  _ParsedBackup _validateAndParsePayload(Object? raw) {
    if (raw is! Map<String, Object?>) {
      throw const ValidationError('備份檔案格式無效：最外層必須為 JSON 物件。');
    }
    final version = raw['schema_version'];
    if (version is bool || version is! int || version != backupSchemaVersion) {
      throw const ValidationError('不支援的備份格式版本（僅支援 v1）。');
    }
    for (final key in _requiredBackupKeys) {
      if (!raw.containsKey(key)) {
        throw ValidationError('備份檔案缺少必要欄位「$key」。');
      }
    }

    String? restoredCurrency;
    final rawCurrency = raw['currency'];
    if (rawCurrency != null) {
      restoredCurrency = normalizeCurrency(_parseStr(rawCurrency, 'currency'));
    }

    final hasBudgetKey = raw.containsKey('monthly_budget');
    Decimal? monthlyBudget;
    if (hasBudgetKey && raw['monthly_budget'] != null) {
      monthlyBudget =
          _parseStrictDecimal(raw['monthly_budget'], 'monthly_budget');
      if (monthlyBudget <= zeroMoney) {
        throw const ValidationError('備份欄位「monthly_budget」必須大於 0。');
      }
    }

    final categories = <(int, CategoriesCompanion)>[];
    final categoryIds = <int>{};
    for (final item in _asMapList(raw, 'categories')) {
      final oldId = _parseInt(item['id'], 'categories.id');
      final catType = CategoryType.fromValue(
        _parseStr(item['category_type'], 'categories.category_type'),
      );
      categories.add((
        oldId,
        CategoriesCompanion.insert(
          name: _parseStr(item['name'], 'categories.name'),
          categoryType: catType.value,
          isSystem:
              drift.Value(_parseBool(item['is_system'], 'categories.is_system')),
          isArchived: drift.Value(
            _parseBool(item['is_archived'], 'categories.is_archived'),
          ),
        ),
      ));
      categoryIds.add(oldId);
    }

    final accounts = <(int, AccountsCompanion)>[];
    final accountIds = <int>{};
    for (final item in _asMapList(raw, 'accounts')) {
      final oldId = _parseInt(item['id'], 'accounts.id');
      final accType = AccountType.fromValue(
        _parseStr(item['account_type'], 'accounts.account_type'),
      );
      accounts.add((
        oldId,
        AccountsCompanion.insert(
          name: _parseStr(item['name'], 'accounts.name'),
          accountType: accType.value,
          currency: drift.Value(
            normalizeCurrency(_parseStr(item['currency'], 'accounts.currency')),
          ),
          initialBalance: drift.Value(
            _parseStrictDecimal(
              item['initial_balance'],
              'accounts.initial_balance',
            ),
          ),
          isDefault: drift.Value(
            _parseBool(item['is_default'], 'accounts.is_default'),
          ),
          isArchived: drift.Value(
            _parseBool(item['is_archived'], 'accounts.is_archived'),
          ),
        ),
      ));
      accountIds.add(oldId);
    }

    final groups = <(int, SplitGroupsCompanion)>[];
    final groupIds = <int>{};
    for (final item in _asMapList(raw, 'split_groups')) {
      final oldId = _parseInt(item['id'], 'split_groups.id');
      groups.add((
        oldId,
        SplitGroupsCompanion.insert(
          name: _parseStr(item['name'], 'split_groups.name'),
          currency: drift.Value(
            normalizeCurrency(
              _parseStr(item['currency'], 'split_groups.currency'),
            ),
          ),
        ),
      ));
      groupIds.add(oldId);
    }

    final members = <(int, int, String, bool)>[];
    final memberIds = <int>{};
    for (final item in _asMapList(raw, 'group_members')) {
      final oldId = _parseInt(item['id'], 'group_members.id');
      final oldGid = _parseInt(item['group_id'], 'group_members.group_id');
      if (!groupIds.contains(oldGid)) {
        throw const ValidationError('備份成員參照了不存在的群組 ID。');
      }
      members.add((
        oldId,
        oldGid,
        _parseStr(item['name'], 'group_members.name'),
        _parseBool(item['is_self'], 'group_members.is_self'),
      ));
      memberIds.add(oldId);
    }

    final expenses = <(
      int,
      int,
      int,
      String,
      Decimal,
      String,
      Decimal,
      Decimal,
      SplitMode,
      RoundingMode,
      DateTime,
    )>[];
    final expenseIds = <int>{};
    for (final item in _asMapList(raw, 'group_expenses')) {
      final oldId = _parseInt(item['id'], 'group_expenses.id');
      final oldGid = _parseInt(item['group_id'], 'group_expenses.group_id');
      final oldPayer =
          _parseInt(item['payer_member_id'], 'group_expenses.payer_member_id');
      if (!groupIds.contains(oldGid) || !memberIds.contains(oldPayer)) {
        throw const ValidationError('備份群組支出參照了不存在的群組或成員 ID。');
      }
      final totalAmt =
          _parseStrictDecimal(item['total_amount'], 'group_expenses.total_amount');
      final rawFx = item['fx_rate'];
      final parsedFx = rawFx != null
          ? _parseStrictRate(rawFx, 'group_expenses.fx_rate')
          : oneRate;
      final rawGroupAmt = item['group_amount'];
      final parsedGroupAmt = rawGroupAmt != null
          ? _parseStrictDecimal(rawGroupAmt, 'group_expenses.group_amount')
          : totalAmt;
      expenses.add((
        oldId,
        oldGid,
        oldPayer,
        _parseStr(item['description'], 'group_expenses.description'),
        totalAmt,
        normalizeCurrency(
          _parseStr(item['currency'], 'group_expenses.currency'),
        ),
        parsedFx,
        parsedGroupAmt,
        SplitMode.fromValue(
          _parseStr(item['split_mode'], 'group_expenses.split_mode'),
        ),
        RoundingMode.fromValue(
          _parseStr(item['rounding_mode'], 'group_expenses.rounding_mode'),
        ),
        _parseDate(item['occurred_on'], 'group_expenses.occurred_on'),
      ));
      expenseIds.add(oldId);
    }

    final splits = <(int, int, Decimal, Decimal?, Decimal?)>[];
    for (final item in _asMapList(raw, 'expense_splits')) {
      final oldEid =
          _parseInt(item['group_expense_id'], 'expense_splits.group_expense_id');
      final oldMid = _parseInt(item['member_id'], 'expense_splits.member_id');
      if (!expenseIds.contains(oldEid) || !memberIds.contains(oldMid)) {
        throw const ValidationError('備份分攤明細參照了不存在的支出或成員 ID。');
      }
      splits.add((
        oldEid,
        oldMid,
        _parseStrictDecimal(item['share_amount'], 'expense_splits.share_amount'),
        _parseOptionalDecimal(
          item['share_weight'],
          'expense_splits.share_weight',
        ),
        _parseOptionalDecimal(
          item['original_share_amount'],
          'expense_splits.original_share_amount',
        ),
      ));
    }

    final settlements =
        <(int, int, int, Decimal, String, DateTime, String)>[];
    for (final item in _asMapList(raw, 'settlement_records')) {
      final oldGid =
          _parseInt(item['group_id'], 'settlement_records.group_id');
      final oldFrom =
          _parseInt(item['from_member_id'], 'settlement_records.from_member_id');
      final oldTo =
          _parseInt(item['to_member_id'], 'settlement_records.to_member_id');
      if (!groupIds.contains(oldGid) ||
          !memberIds.contains(oldFrom) ||
          !memberIds.contains(oldTo)) {
        throw const ValidationError('備份還款紀錄參照了不存在的群組或成員 ID。');
      }
      settlements.add((
        oldGid,
        oldFrom,
        oldTo,
        _parseStrictDecimal(item['amount'], 'settlement_records.amount'),
        normalizeCurrency(
          _parseStr(item['currency'], 'settlement_records.currency'),
        ),
        _parseDate(item['settled_on'], 'settlement_records.settled_on'),
        _parseStr(item['note'], 'settlement_records.note'),
      ));
    }

    final recurringRules = <(
      int,
      int,
      int,
      String,
      TransactionType,
      Decimal,
      String,
      RecurringFrequency,
      int?,
      int?,
      int?,
      DateTime,
      DateTime,
      bool,
    )>[];
    final recurringRuleIds = <int>{};
    if (raw.containsKey('recurring_rules')) {
      for (final item
          in _asOptionalMapList(raw, 'recurring_rules', 'recurring_rules')) {
        final oldId = _parseInt(item['id'], 'recurring_rules.id');
        final oldAcc =
            _parseInt(item['account_id'], 'recurring_rules.account_id');
        final oldCat =
            _parseInt(item['category_id'], 'recurring_rules.category_id');
        if (!accountIds.contains(oldAcc) || !categoryIds.contains(oldCat)) {
          throw const ValidationError('備份定期規則參照了不存在的帳戶或分類 ID。');
        }
        recurringRules.add((
          oldId,
          oldAcc,
          oldCat,
          _parseStr(item['name'], 'recurring_rules.name'),
          TransactionType.fromValue(
            _parseStr(
              item['transaction_type'],
              'recurring_rules.transaction_type',
            ),
          ),
          _parseStrictDecimal(item['amount'], 'recurring_rules.amount'),
          normalizeCurrency(
            _parseStr(item['currency'], 'recurring_rules.currency'),
          ),
          RecurringFrequency.fromValue(
            _parseStr(item['frequency'], 'recurring_rules.frequency'),
          ),
          _parseOptionalInt(
            item['day_of_month'],
            'recurring_rules.day_of_month',
          ),
          _parseOptionalInt(item['weekday'], 'recurring_rules.weekday'),
          _parseOptionalInt(item['nth_weekday'], 'recurring_rules.nth_weekday'),
          _parseDate(item['start_on'], 'recurring_rules.start_on'),
          _parseDate(item['next_run_on'], 'recurring_rules.next_run_on'),
          _parseBool(item['is_active'], 'recurring_rules.is_active'),
        ));
        recurringRuleIds.add(oldId);
      }
    }

    final merchantRules = <(int, String, int, bool)>[];
    if (raw.containsKey('merchant_category_rules')) {
      for (final item in _asOptionalMapList(
        raw,
        'merchant_category_rules',
        'merchant_category_rules',
      )) {
        final oldCat = _parseInt(
          item['category_id'],
          'merchant_category_rules.category_id',
        );
        if (!categoryIds.contains(oldCat)) {
          throw const ValidationError('備份商戶分類規則參照了不存在的分類 ID。');
        }
        merchantRules.add((
          oldCat,
          _parseStr(item['keyword'], 'merchant_category_rules.keyword'),
          _parseInt(item['priority'], 'merchant_category_rules.priority'),
          _parseBool(item['is_system'], 'merchant_category_rules.is_system'),
        ));
      }
    }

    final exchangeRates = <ExchangeRatesCompanion>[];
    if (raw.containsKey('exchange_rates')) {
      for (final item in _asOptionalMapList(
        raw,
        'exchange_rates',
        'exchange_rates',
      )) {
        final rawSource = item.containsKey('source') ? item['source'] : 'manual';
        exchangeRates.add(
          ExchangeRatesCompanion.insert(
            fromCurrency: normalizeCurrency(
              _parseStr(item['from_currency'], 'exchange_rates.from_currency'),
            ),
            toCurrency: normalizeCurrency(
              _parseStr(item['to_currency'], 'exchange_rates.to_currency'),
            ),
            rate: _parseStrictRate(item['rate'], 'exchange_rates.rate'),
            asOfDate:
                _parseDate(item['as_of_date'], 'exchange_rates.as_of_date'),
            source: drift.Value(
              _parseStr(rawSource, 'exchange_rates.source'),
            ),
          ),
        );
      }
    }

    final transactions = <(
      int,
      int?,
      int?,
      int?,
      int?,
      TransactionType,
      Decimal,
      String,
      Decimal,
      Decimal?,
      Decimal?,
      DateTime,
      String,
      String?,
    )>[];
    for (final item in _asMapList(raw, 'transactions')) {
      final txType = TransactionType.fromValue(
        _parseStr(item['transaction_type'], 'transactions.transaction_type'),
      );
      final oldAcc = _parseInt(item['account_id'], 'transactions.account_id');
      final oldToAcc =
          _parseOptionalInt(item['to_account_id'], 'transactions.to_account_id');
      final oldCat =
          _parseOptionalInt(item['category_id'], 'transactions.category_id');
      final oldSrcExp = _parseOptionalInt(
        item['source_group_expense_id'],
        'transactions.source_group_expense_id',
      );
      final oldRrId = _parseOptionalInt(
        item['recurring_rule_id'],
        'transactions.recurring_rule_id',
      );
      if (!accountIds.contains(oldAcc)) {
        throw const ValidationError('備份交易參照了不存在的帳戶 ID。');
      }
      if (oldToAcc != null && !accountIds.contains(oldToAcc)) {
        throw const ValidationError('備份交易參照了不存在的轉入帳戶 ID。');
      }
      if (oldCat != null && !categoryIds.contains(oldCat)) {
        throw const ValidationError('備份交易參照了不存在的分類 ID。');
      }
      if (oldSrcExp != null && !expenseIds.contains(oldSrcExp)) {
        throw const ValidationError('備份交易參照了不存在的群組支出 ID。');
      }
      if (oldRrId != null && !recurringRuleIds.contains(oldRrId)) {
        throw const ValidationError('備份交易參照了不存在的定期規則 ID。');
      }

      final rawFp = item['receipt_fingerprint'];
      if (rawFp != null && rawFp is! String) {
        throw const ValidationError('備份交易的「receipt_fingerprint」格式無效。');
      }
      final rawFx = item['fx_rate'];
      final parsedFx = rawFx != null
          ? _parseStrictRate(rawFx, 'transactions.fx_rate')
          : oneRate;

      transactions.add((
        oldAcc,
        oldToAcc,
        oldCat,
        oldSrcExp,
        oldRrId,
        txType,
        _parseStrictDecimal(item['amount'], 'transactions.amount'),
        normalizeCurrency(_parseStr(item['currency'], 'transactions.currency')),
        parsedFx,
        _parseOptionalDecimal(item['base_amount'], 'transactions.base_amount'),
        _parseOptionalDecimal(item['to_amount'], 'transactions.to_amount'),
        _parseDate(item['occurred_on'], 'transactions.occurred_on'),
        _parseStr(item['note'], 'transactions.note'),
        rawFp as String?,
      ));
    }

    return _ParsedBackup(
      categories: categories,
      accounts: accounts,
      groups: groups,
      members: members,
      expenses: expenses,
      splits: splits,
      settlements: settlements,
      recurringRules: recurringRules,
      merchantRules: merchantRules,
      exchangeRates: exchangeRates,
      transactions: transactions,
      hasMonthlyBudgetKey: hasBudgetKey,
      monthlyBudget: monthlyBudget,
      currency: restoredCurrency,
    );
  }

  List<Map<String, Object?>> _asMapList(
    Map<String, Object?> payload,
    String key,
  ) {
    final raw = payload[key];
    if (raw is! List<Object?>) {
      throw ValidationError('備份檔案缺少有效陣列欄位「$key」。');
    }
    return [
      for (final item in raw)
        if (item is Map<String, Object?>)
          item
        else
          throw ValidationError('備份檔案缺少有效陣列欄位「$key」。'),
    ];
  }

  List<Map<String, Object?>> _asOptionalMapList(
    Map<String, Object?> payload,
    String key,
    String label,
  ) {
    final raw = payload[key];
    if (raw == null) {
      return const [];
    }
    if (raw is! List<Object?>) {
      throw ValidationError('備份檔案的「$label」格式無效。');
    }
    return [
      for (final item in raw)
        if (item is Map<String, Object?>)
          item
        else
          throw ValidationError('備份檔案的「$label」格式無效。'),
    ];
  }

  Decimal _parseStrictDecimal(Object? value, String label) {
    if (value is double || value is bool) {
      throw ValidationError('備份欄位「$label」不可使用浮點數或布林值。');
    }
    if (value is! String && value is! int && value is! Decimal) {
      throw ValidationError('備份欄位「$label」金額格式無效。');
    }
    try {
      return quantizeMoney(value!);
    } on Object {
      throw ValidationError('備份欄位「$label」金額無法解析。');
    }
  }

  Decimal? _parseOptionalDecimal(Object? value, String label) {
    if (value == null) {
      return null;
    }
    return _parseStrictDecimal(value, label);
  }

  Decimal _parseStrictRate(Object? value, String label) {
    if (value is double || value is bool) {
      throw ValidationError('備份欄位「$label」不可使用浮點數或布林值。');
    }
    if (value is! String && value is! int && value is! Decimal) {
      throw ValidationError('備份欄位「$label」匯率格式無效。');
    }
    try {
      return quantizeRate(value!);
    } on Object {
      throw ValidationError('備份欄位「$label」匯率無法解析。');
    }
  }

  int _parseInt(Object? value, String label) {
    if (value is bool || value is! int) {
      throw ValidationError('備份欄位「$label」必須為整數 ID。');
    }
    return value;
  }

  int? _parseOptionalInt(Object? value, String label) {
    if (value == null) {
      return null;
    }
    return _parseInt(value, label);
  }

  bool _parseBool(Object? value, String label) {
    if (value is! bool) {
      throw ValidationError('備份欄位「$label」必須為布林值。');
    }
    return value;
  }

  String _parseStr(Object? value, String label) {
    if (value is! String) {
      throw ValidationError('備份欄位「$label」必須為文字。');
    }
    return value;
  }

  DateTime _parseDate(Object? value, String label) {
    final raw = _parseStr(value, label);
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw);
    if (match == null) {
      throw ValidationError('備份欄位「$label」日期格式無效：$raw。');
    }
    final y = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final candidate = DateTime(y, m, d);
    if (candidate.year != y || candidate.month != m || candidate.day != d) {
      throw ValidationError('備份欄位「$label」日期格式無效：$raw。');
    }
    return candidate;
  }
}
