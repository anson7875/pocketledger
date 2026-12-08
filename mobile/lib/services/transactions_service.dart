import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/converters.dart';
import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/overview.dart';
import 'fx_lookup_service.dart';

class TransactionView {
  const TransactionView({
    required this.id,
    required this.transactionType,
    required this.accountId,
    required this.accountName,
    required this.toAccountId,
    required this.toAccountName,
    required this.toCurrency,
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    required this.currency,
    required this.fxRate,
    required this.baseAmount,
    required this.toAmount,
    required this.occurredOn,
    required this.note,
    required this.sourceGroupExpenseId,
    required this.sourceGroupId,
    required this.recurringRuleId,
    required this.receiptFingerprint,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final TransactionType transactionType;
  final int accountId;
  final String accountName;
  final int? toAccountId;
  final String? toAccountName;
  final String? toCurrency;
  final int? categoryId;
  final String? categoryName;
  final Decimal amount;
  final String currency;
  final Decimal fxRate;
  final Decimal baseAmount;
  final Decimal? toAmount;
  final DateTime occurredOn;
  final String note;
  final int? sourceGroupExpenseId;
  final int? sourceGroupId;
  final int? recurringRuleId;
  final String? receiptFingerprint;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class TransactionsService {
  TransactionsService(this._db, this._fxService);

  final AppDatabase _db;
  final FxLookupService _fxService;

  Future<List<TransactionView>> listTransactions({
    String? month,
    TransactionType? transactionType,
    int? categoryId,
    int? accountId,
    int? limit,
  }) async {
    final query = _db.select(_db.transactions)
      ..orderBy([
        (t) => drift.OrderingTerm.desc(t.occurredOn),
        (t) => drift.OrderingTerm.desc(t.id),
      ]);

    if (month != null && month.trim().isNotEmpty) {
      final (year, monthNum) = parseMonthParam(month);
      final (startDate, endDate) = monthDateRange(year, monthNum);
      final startIso = IsoDateTextConverter.formatIsoDate(startDate);
      final endIso = IsoDateTextConverter.formatIsoDate(endDate);
      query.where(
        (t) =>
            t.occurredOn.isBiggerOrEqualValue(startIso) &
            t.occurredOn.isSmallerOrEqualValue(endIso),
      );
    }

    if (transactionType != null) {
      query.where((t) => t.transactionType.equals(transactionType.value));
    }

    if (categoryId != null) {
      query.where((t) => t.categoryId.equals(categoryId));
    }

    if (accountId != null) {
      query.where(
        (t) => t.accountId.equals(accountId) | t.toAccountId.equals(accountId),
      );
    }

    if (limit != null) {
      query.limit(limit);
    }

    final rows = await query.get();
    return _hydrateViews(rows);
  }

  Future<TransactionView> getTransaction(int transactionId) async {
    final tx = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(transactionId)))
        .getSingleOrNull();
    if (tx == null) {
      throw NotFoundError('找不到交易紀錄（ID: $transactionId）。');
    }
    final views = await _hydrateViews([tx]);
    return views.first;
  }

  Future<TransactionView> createTransaction({
    required TransactionType transactionType,
    required int accountId,
    required Decimal amount,
    int? toAccountId,
    Decimal? toAmount,
    int? categoryId,
    DateTime? occurredOn,
    String note = '',
    String? receiptFingerprint,
    String baseCurrency = 'HKD',
  }) async {
    final (account, toAccount, _, qAmount) = await _validateAndResolve(
      txType: transactionType,
      accountId: accountId,
      toAccountId: toAccountId,
      categoryId: categoryId,
      amount: amount,
      checkAccountActive: true,
      checkToAccountActive: true,
      checkCategoryActive: true,
    );

    final cleanedNote = _normalizeNote(note);
    final now = DateTime.now();
    final txDate = occurredOn != null
        ? DateTime(occurredOn.year, occurredOn.month, occurredOn.day)
        : DateTime(now.year, now.month, now.day);

    final (fxRate, baseAmount, resolvedToAmount) = await _resolveTxFx(
      txType: transactionType,
      account: account,
      toAccount: toAccount,
      amount: qAmount,
      txDate: txDate,
      baseCurrency: baseCurrency,
      explicitToAmount: toAmount,
    );

    final inserted = await _db.into(_db.transactions).insertReturning(
          TransactionsCompanion.insert(
            transactionType: transactionType.value,
            accountId: account.id,
            toAccountId: drift.Value(toAccountId),
            categoryId: drift.Value(categoryId),
            amount: qAmount,
            currency: drift.Value(account.currency),
            fxRate: drift.Value(fxRate),
            baseAmount: drift.Value(baseAmount),
            toAmount: drift.Value(resolvedToAmount),
            occurredOn: txDate,
            note: drift.Value(cleanedNote),
            receiptFingerprint: drift.Value(receiptFingerprint),
          ),
        );

    final views = await _hydrateViews([inserted]);
    return views.first;
  }

  Future<TransactionView> updateTransaction(
    int transactionId, {
    TransactionType? transactionType,
    int? accountId,
    int? toAccountId,
    Decimal? toAmount,
    int? categoryId,
    Decimal? amount,
    DateTime? occurredOn,
    String? note,
    String baseCurrency = 'HKD',
  }) async {
    final tx = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(transactionId)))
        .getSingleOrNull();
    if (tx == null) {
      throw NotFoundError('找不到交易紀錄（ID: $transactionId）。');
    }
    if (tx.sourceGroupExpenseId != null) {
      throw const ValidationError('此筆支出與群組分帳連動，請前往對應分帳群組進行編輯或刪除。');
    }

    final targetType =
        transactionType ?? TransactionType.fromValue(tx.transactionType);
    final targetAccountId = accountId ?? tx.accountId;

    final int? targetToAccountId;
    final int? targetCategoryId;
    if (targetType == TransactionType.transfer) {
      targetToAccountId = toAccountId ?? tx.toAccountId;
      targetCategoryId = categoryId;
    } else {
      targetToAccountId = toAccountId;
      targetCategoryId = categoryId ?? tx.categoryId;
    }

    final targetAmount = amount ?? tx.amount;
    final targetDate = occurredOn != null
        ? DateTime(occurredOn.year, occurredOn.month, occurredOn.day)
        : tx.occurredOn;

    final (account, toAccount, _, qAmount) = await _validateAndResolve(
      txType: targetType,
      accountId: targetAccountId,
      toAccountId: targetToAccountId,
      categoryId: targetCategoryId,
      amount: targetAmount,
      checkAccountActive: targetAccountId != tx.accountId,
      checkToAccountActive:
          targetToAccountId != null && targetToAccountId != tx.toAccountId,
      checkCategoryActive:
          targetCategoryId != null && targetCategoryId != tx.categoryId,
    );

    final sameTransferInputs = targetType == TransactionType.transfer &&
        tx.transactionType == TransactionType.transfer.value &&
        tx.amount == qAmount &&
        tx.accountId == account.id &&
        tx.toAccountId == targetToAccountId &&
        tx.occurredOn == targetDate;

    final (fxRate, baseAmount, resolvedToAmount) = await _resolveTxFx(
      txType: targetType,
      account: account,
      toAccount: toAccount,
      amount: qAmount,
      txDate: targetDate,
      baseCurrency: baseCurrency,
      explicitToAmount: toAmount,
      fallbackExistingToAmount: sameTransferInputs ? tx.toAmount : null,
    );

    final nextNote = note != null ? _normalizeNote(note) : tx.note;

    await (_db.update(_db.transactions)..where((t) => t.id.equals(transactionId)))
        .write(
      TransactionsCompanion(
        transactionType: drift.Value(targetType.value),
        accountId: drift.Value(account.id),
        currency: drift.Value(account.currency),
        toAccountId: drift.Value(targetToAccountId),
        categoryId: drift.Value(targetCategoryId),
        amount: drift.Value(qAmount),
        fxRate: drift.Value(fxRate),
        baseAmount: drift.Value(baseAmount),
        toAmount: drift.Value(resolvedToAmount),
        occurredOn: drift.Value(targetDate),
        note: drift.Value(nextNote),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );

    return getTransaction(transactionId);
  }

  Future<void> deleteTransaction(int transactionId) async {
    final tx = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(transactionId)))
        .getSingleOrNull();
    if (tx == null) {
      throw NotFoundError('找不到交易紀錄（ID: $transactionId）。');
    }
    if (tx.sourceGroupExpenseId != null) {
      throw const ValidationError('此筆支出與群組分帳連動，請前往對應分帳群組進行編輯或刪除。');
    }
    await (_db.delete(_db.transactions)
          ..where((t) => t.id.equals(transactionId)))
        .go();
  }

  Future<(Account, Account?, Category?, Decimal)> _validateAndResolve({
    required TransactionType txType,
    required int accountId,
    required int? toAccountId,
    required int? categoryId,
    required Decimal amount,
    required bool checkAccountActive,
    required bool checkToAccountActive,
    required bool checkCategoryActive,
  }) async {
    final qAmount = quantizeMoney(amount);
    if (qAmount <= zeroMoney) {
      throw const ValidationError('金額必須大於 0。');
    }

    final account = await _getAccountOrThrow(accountId, label: '帳戶');
    if (checkAccountActive && account.isArchived) {
      throw const ValidationError('已封存的帳戶無法新增或轉入此交易。');
    }

    Account? toAccount;
    Category? category;

    if (txType == TransactionType.transfer) {
      if (toAccountId == null) {
        throw const ValidationError('轉帳必須指定轉入帳戶。');
      }
      if (toAccountId == accountId) {
        throw const ValidationError('轉帳的轉出與轉入帳戶不可相同。');
      }
      if (categoryId != null) {
        throw const ValidationError('轉帳不需指定分類。');
      }
      toAccount = await _getAccountOrThrow(toAccountId, label: '轉入帳戶');
      if (checkToAccountActive && toAccount.isArchived) {
        throw const ValidationError('已封存的轉入帳戶無法接收轉帳。');
      }
    } else {
      if (toAccountId != null) {
        throw const ValidationError('只有轉帳才需要指定轉入帳戶。');
      }
      if (categoryId == null) {
        throw const ValidationError('支出或收入交易必須指定分類。');
      }
      category = await _getCategoryOrThrow(categoryId);
      if (checkCategoryActive && category.isArchived) {
        throw const ValidationError('已封存的分類無法用於此交易。');
      }
      if (category.categoryType != txType.value) {
        throw const ValidationError('分類類型與交易類型不相符。');
      }
    }

    return (account, toAccount, category, qAmount);
  }

  Future<(Decimal, Decimal, Decimal?)> _resolveTxFx({
    required TransactionType txType,
    required Account account,
    required Account? toAccount,
    required Decimal amount,
    required DateTime txDate,
    required String baseCurrency,
    required Decimal? explicitToAmount,
    Decimal? fallbackExistingToAmount,
  }) async {
    if (txType != TransactionType.transfer && explicitToAmount != null) {
      throw const ValidationError('只有轉帳交易才可指定轉入金額。');
    }

    final normBase = normalizeCurrency(baseCurrency);
    final fxRate = await _fxService.resolveRate(
      fromCurrency: account.currency,
      toCurrency: normBase,
      asOfDate: txDate,
    );
    final baseAmount = convertAmount(amount, fxRate);

    Decimal? toAmount;
    if (txType == TransactionType.transfer && toAccount != null) {
      if (account.currency == toAccount.currency) {
        if (explicitToAmount != null &&
            quantizeMoney(explicitToAmount) != amount) {
          throw const ValidationError('同幣別轉帳的轉出與轉入金額必須相同。');
        }
        toAmount = null;
      } else if (explicitToAmount != null) {
        final qTo = quantizeMoney(explicitToAmount);
        if (qTo <= zeroMoney) {
          throw const ValidationError('轉入金額必須大於 0。');
        }
        toAmount = qTo;
      } else if (fallbackExistingToAmount != null) {
        toAmount = fallbackExistingToAmount;
      } else {
        final crossRate = await _fxService.resolveRate(
          fromCurrency: account.currency,
          toCurrency: toAccount.currency,
          asOfDate: txDate,
        );
        toAmount = convertAmount(amount, crossRate);
      }
    }

    return (fxRate, baseAmount, toAmount);
  }

  Future<List<TransactionView>> _hydrateViews(List<Transaction> rows) async {
    if (rows.isEmpty) {
      return const [];
    }

    final accountIds = <int>{};
    final categoryIds = <int>{};
    final expenseIds = <int>{};
    for (final row in rows) {
      accountIds.add(row.accountId);
      if (row.toAccountId != null) {
        accountIds.add(row.toAccountId!);
      }
      if (row.categoryId != null) {
        categoryIds.add(row.categoryId!);
      }
      if (row.sourceGroupExpenseId != null) {
        expenseIds.add(row.sourceGroupExpenseId!);
      }
    }

    final accountRows = await (_db.select(_db.accounts)
          ..where((t) => t.id.isIn(accountIds)))
        .get();
    final accountMeta = {
      for (final acc in accountRows) acc.id: (acc.name, acc.currency),
    };

    final categoryNames = <int, String>{};
    if (categoryIds.isNotEmpty) {
      final catRows = await (_db.select(_db.categories)
            ..where((t) => t.id.isIn(categoryIds)))
          .get();
      for (final cat in catRows) {
        categoryNames[cat.id] = cat.name;
      }
    }

    final groupIdsByExpense = <int, int>{};
    if (expenseIds.isNotEmpty) {
      final expRows = await (_db.select(_db.groupExpenses)
            ..where((t) => t.id.isIn(expenseIds)))
          .get();
      for (final exp in expRows) {
        groupIdsByExpense[exp.id] = exp.groupId;
      }
    }

    return [
      for (final tx in rows)
        _toView(tx, accountMeta, categoryNames, groupIdsByExpense),
    ];
  }

  TransactionView _toView(
    Transaction tx,
    Map<int, (String, String)> accountMeta,
    Map<int, String> categoryNames,
    Map<int, int> groupIdsByExpense,
  ) {
    final srcMeta = accountMeta[tx.accountId] ?? ('', tx.currency);
    String? toName;
    String? toCurrency;
    if (tx.toAccountId != null) {
      final dstMeta = accountMeta[tx.toAccountId!] ?? ('', tx.currency);
      toName = dstMeta.$1;
      toCurrency = dstMeta.$2;
    }

    final baseAmt =
        tx.baseAmount != null ? quantizeMoney(tx.baseAmount!) : tx.amount;

    return TransactionView(
      id: tx.id,
      transactionType: TransactionType.fromValue(tx.transactionType),
      accountId: tx.accountId,
      accountName: srcMeta.$1,
      toAccountId: tx.toAccountId,
      toAccountName: toName,
      toCurrency: toCurrency,
      categoryId: tx.categoryId,
      categoryName:
          tx.categoryId != null ? (categoryNames[tx.categoryId!] ?? '') : null,
      amount: tx.amount,
      currency: tx.currency,
      fxRate: quantizeRate(tx.fxRate),
      baseAmount: baseAmt,
      toAmount: tx.toAmount != null ? quantizeMoney(tx.toAmount!) : null,
      occurredOn: tx.occurredOn,
      note: tx.note,
      sourceGroupExpenseId: tx.sourceGroupExpenseId,
      sourceGroupId: tx.sourceGroupExpenseId != null
          ? groupIdsByExpense[tx.sourceGroupExpenseId!]
          : null,
      recurringRuleId: tx.recurringRuleId,
      receiptFingerprint: tx.receiptFingerprint,
      createdAt: tx.createdAt,
      updatedAt: tx.updatedAt,
    );
  }

  Future<Account> _getAccountOrThrow(
    int accountId, {
    String label = '帳戶',
  }) async {
    final row = await (_db.select(_db.accounts)
          ..where((t) => t.id.equals(accountId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到$label（ID: $accountId）。');
    }
    return row;
  }

  Future<Category> _getCategoryOrThrow(int categoryId) async {
    final row = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(categoryId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到分類（ID: $categoryId）。');
    }
    return row;
  }

  String _normalizeNote(String note) {
    final cleaned = note.trim();
    if (cleaned.length > 200) {
      throw const ValidationError('備註不可超過 200 個字元。');
    }
    return cleaned;
  }
}
