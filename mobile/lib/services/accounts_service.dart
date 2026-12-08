import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/balances.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import 'fx_lookup_service.dart';

class AccountSummary {
  const AccountSummary({
    required this.id,
    required this.name,
    required this.accountType,
    required this.currency,
    required this.initialBalance,
    required this.balance,
    required this.isDefault,
    required this.isArchived,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final AccountType accountType;
  final String currency;
  final Decimal initialBalance;
  final Decimal balance;
  final bool isDefault;
  final bool isArchived;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class AccountsService {
  AccountsService(this._db, this._fxService);

  final AppDatabase _db;
  final FxLookupService _fxService;

  Future<AccountSummary> seedStarterAccountIfEmpty({
    String defaultCurrency = 'HKD',
  }) async {
    final existing = await (_db.select(_db.accounts)..limit(1)).get();
    if (existing.isNotEmpty) {
      final first = existing.first;
      final flows = await _computeFlowsByAccount();
      return _toSummary(first, flows);
    }
    return createAccount(
      name: '現金',
      accountType: AccountType.cash,
      initialBalance: zeroMoney,
      currency: defaultCurrency,
      isDefault: true,
    );
  }

  Future<List<AccountSummary>> listAccounts({
    bool includeArchived = false,
  }) async {
    final query = _db.select(_db.accounts)
      ..orderBy([
        (t) => drift.OrderingTerm.asc(t.isArchived),
        (t) => drift.OrderingTerm.desc(t.isDefault),
        (t) => drift.OrderingTerm.asc(t.id),
      ]);
    if (!includeArchived) {
      query.where((t) => t.isArchived.equals(false));
    }
    final rows = await query.get();
    final flows = await _computeFlowsByAccount();
    return [for (final row in rows) _toSummary(row, flows)];
  }

  Future<AccountSummary> getAccount(int accountId) async {
    final row = await _getAccountRow(accountId);
    final flows = await _computeFlowsByAccount();
    return _toSummary(row, flows);
  }

  Future<Decimal> convertBalanceToBase({
    required Decimal balance,
    required String currency,
    required String baseCurrency,
  }) async {
    final qBalance = quantizeMoney(balance);
    final normCur = normalizeCurrency(currency);
    final normBase = normalizeCurrency(baseCurrency);
    if (normCur == normBase || qBalance == zeroMoney) {
      return qBalance;
    }
    try {
      final rate = await _fxService.resolveRate(
        fromCurrency: normCur,
        toCurrency: normBase,
      );
      return convertAmount(qBalance, rate);
    } on NotFoundError {
      return qBalance;
    }
  }

  Future<int> countAccountTransactions(int accountId) async {
    final countExp = _db.transactions.id.count();
    final query = _db.selectOnly(_db.transactions)
      ..addColumns([countExp])
      ..where(
        _db.transactions.accountId.equals(accountId) |
            _db.transactions.toAccountId.equals(accountId),
      );
    final row = await query.getSingle();
    return row.read(countExp) ?? 0;
  }

  Future<AccountSummary> createAccount({
    required String name,
    required AccountType accountType,
    Decimal? initialBalance,
    String currency = 'HKD',
    bool isDefault = false,
  }) async {
    final cleanedName = _normalizeName(name);
    final cleanedCurrency = normalizeCurrency(currency);
    final qInitial = quantizeMoney(initialBalance ?? zeroMoney);

    final existing = await (_db.select(_db.accounts)
          ..where((t) => t.name.equals(cleanedName)))
        .getSingleOrNull();
    if (existing != null) {
      throw ConflictError('帳戶名稱「$cleanedName」已存在。');
    }

    final created = await _db.transaction(() async {
      final activeDefault = await (_db.select(_db.accounts)
            ..where(
              (t) => t.isDefault.equals(true) & t.isArchived.equals(false),
            )
            ..limit(1))
          .getSingleOrNull();
      final effectiveDefault = isDefault || activeDefault == null;
      if (effectiveDefault) {
        await _clearDefaultFlags();
      }

      return _db.into(_db.accounts).insertReturning(
            AccountsCompanion.insert(
              name: cleanedName,
              accountType: accountType.value,
              currency: drift.Value(cleanedCurrency),
              initialBalance: drift.Value(qInitial),
              isDefault: drift.Value(effectiveDefault),
              isArchived: const drift.Value(false),
            ),
          );
    });

    final flows = await _computeFlowsByAccount();
    return _toSummary(created, flows);
  }

  Future<AccountSummary> updateAccount(
    int accountId, {
    String? name,
    AccountType? accountType,
    Decimal? initialBalance,
    bool? isDefault,
    bool? isArchived,
  }) async {
    await _db.transaction(() async {
      final account = await _getAccountRow(accountId);

      var nextName = account.name;
      if (name != null) {
        final cleanedName = _normalizeName(name);
        final dup = await (_db.select(_db.accounts)
              ..where(
                (t) => t.name.equals(cleanedName) & t.id.equals(accountId).not(),
              ))
            .getSingleOrNull();
        if (dup != null) {
          throw ConflictError('帳戶名稱「$cleanedName」已存在。');
        }
        nextName = cleanedName;
      }

      final nextType = accountType?.value ?? account.accountType;
      final nextInitial = initialBalance != null
          ? quantizeMoney(initialBalance)
          : account.initialBalance;

      final targetArchived = isArchived ?? account.isArchived;
      if (isDefault == true && targetArchived) {
        throw const ValidationError('已封存的帳戶無法設為預設帳戶。');
      }

      var nextDefault = account.isDefault;
      if (isArchived != null) {
        if (isArchived && account.isDefault) {
          nextDefault = false;
        } else if (!isArchived) {
          final activeDefault = await (_db.select(_db.accounts)
                ..where(
                  (t) => t.isDefault.equals(true) & t.isArchived.equals(false),
                )
                ..limit(1))
              .getSingleOrNull();
          if (activeDefault == null) {
            nextDefault = true;
          }
        }
      }

      if (isDefault == true) {
        await _clearDefaultFlags(excludeId: accountId);
        nextDefault = true;
      } else if (isDefault == false) {
        nextDefault = false;
      }

      await (_db.update(_db.accounts)..where((t) => t.id.equals(accountId)))
          .write(
        AccountsCompanion(
          name: drift.Value(nextName),
          accountType: drift.Value(nextType),
          initialBalance: drift.Value(nextInitial),
          isDefault: drift.Value(nextDefault),
          isArchived: drift.Value(targetArchived),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );

      if (isArchived == true && account.isDefault) {
        await _promoteFirstActiveAccount(excludeId: accountId);
      }
    });

    return getAccount(accountId);
  }

  Future<AccountSummary> archiveAccount(int accountId) =>
      updateAccount(accountId, isArchived: true);

  Future<AccountSummary> unarchiveAccount(int accountId) =>
      updateAccount(accountId, isArchived: false);

  Future<void> deleteAccount(int accountId) async {
    final account = await _getAccountRow(accountId);
    final txCount = await countAccountTransactions(accountId);
    if (txCount > 0) {
      throw const ResourceInUseError('此帳戶已有交易紀錄，無法刪除，請改用封存。');
    }

    await _db.transaction(() async {
      await (_db.delete(_db.accounts)..where((t) => t.id.equals(accountId)))
          .go();
      if (account.isDefault) {
        await _promoteFirstActiveAccount();
      }
    });
  }

  Future<Map<int, (Decimal inflows, Decimal outflows)>>
      _computeFlowsByAccount() async {
    final rows = await _db.select(_db.transactions).get();
    final inflowsMap = <int, Decimal>{};
    final outflowsMap = <int, Decimal>{};

    void addInflow(int id, Decimal amt) {
      inflowsMap[id] = (inflowsMap[id] ?? zeroMoney) + amt;
    }

    void addOutflow(int id, Decimal amt) {
      outflowsMap[id] = (outflowsMap[id] ?? zeroMoney) + amt;
    }

    for (final tx in rows) {
      final amount = quantizeMoney(tx.amount);
      if (tx.transactionType == TransactionType.income.value) {
        addInflow(tx.accountId, amount);
      } else if (tx.transactionType == TransactionType.expense.value) {
        addOutflow(tx.accountId, amount);
      } else if (tx.transactionType == TransactionType.transfer.value) {
        addOutflow(tx.accountId, amount);
        if (tx.toAccountId != null) {
          final credited =
              tx.toAmount != null ? quantizeMoney(tx.toAmount!) : amount;
          addInflow(tx.toAccountId!, credited);
        }
      }
    }

    final ids = {...inflowsMap.keys, ...outflowsMap.keys};
    return {
      for (final id in ids)
        id: (inflowsMap[id] ?? zeroMoney, outflowsMap[id] ?? zeroMoney),
    };
  }

  AccountSummary _toSummary(
    Account account,
    Map<int, (Decimal inflows, Decimal outflows)> flows,
  ) {
    final pair = flows[account.id] ?? (zeroMoney, zeroMoney);
    final balance = calculateAccountBalance(
      account.initialBalance,
      inflows: pair.$1,
      outflows: pair.$2,
    );
    return AccountSummary(
      id: account.id,
      name: account.name,
      accountType: AccountType.fromValue(account.accountType),
      currency: account.currency,
      initialBalance: account.initialBalance,
      balance: balance,
      isDefault: account.isDefault,
      isArchived: account.isArchived,
      createdAt: account.createdAt,
      updatedAt: account.updatedAt,
    );
  }

  Future<Account> _getAccountRow(int accountId) async {
    final row = await (_db.select(_db.accounts)
          ..where((t) => t.id.equals(accountId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到帳戶（ID: $accountId）。');
    }
    return row;
  }

  Future<void> _clearDefaultFlags({int? excludeId}) async {
    final stmt = _db.update(_db.accounts);
    if (excludeId != null) {
      stmt.where((t) => t.id.equals(excludeId).not());
    }
    await stmt.write(const AccountsCompanion(isDefault: drift.Value(false)));
  }

  Future<void> _promoteFirstActiveAccount({int? excludeId}) async {
    final query = _db.select(_db.accounts)
      ..where((t) => t.isArchived.equals(false))
      ..orderBy([(t) => drift.OrderingTerm.asc(t.id)])
      ..limit(1);
    if (excludeId != null) {
      query.where((t) => t.id.equals(excludeId).not());
    }
    final candidate = await query.getSingleOrNull();
    if (candidate != null) {
      await (_db.update(_db.accounts)..where((t) => t.id.equals(candidate.id)))
          .write(const AccountsCompanion(isDefault: drift.Value(true)));
    }
  }

  String _normalizeName(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('帳戶名稱不可為空。');
    }
    if (cleaned.length > 80) {
      throw const ValidationError('帳戶名稱不可超過 80 個字元。');
    }
    return cleaned;
  }
}
