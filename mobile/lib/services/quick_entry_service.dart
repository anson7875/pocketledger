import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/quick_entry.dart';
import 'transactions_service.dart';

class QuickEntryPreview {
  const QuickEntryPreview({
    required this.transactionType,
    required this.amount,
    required this.currency,
    required this.note,
    required this.categoryName,
    required this.categoryId,
    required this.categoryWillBeCreated,
    required this.accountId,
    required this.accountName,
  });

  final TransactionType transactionType;
  final Decimal amount;
  final String currency;
  final String note;
  final String categoryName;
  final int? categoryId;
  final bool categoryWillBeCreated;
  final int accountId;
  final String accountName;
}

class QuickEntryService {
  QuickEntryService(this._db, this._transactionsService);

  final AppDatabase _db;
  final TransactionsService _transactionsService;

  Future<QuickEntryPreview> previewQuickEntry(String rawText) async {
    final (parsed, account, category, resolvedCatName, willCreate) =
        await _parseAndResolve(rawText);
    return QuickEntryPreview(
      transactionType: parsed.transactionType,
      amount: parsed.amount,
      currency: account.currency,
      note: parsed.note,
      categoryName: resolvedCatName,
      categoryId: category?.id,
      categoryWillBeCreated: willCreate,
      accountId: account.id,
      accountName: account.name,
    );
  }

  Future<TransactionView> createQuickEntry(
    String rawText, {
    DateTime? occurredOn,
    String baseCurrency = 'HKD',
  }) async {
    return _db.transaction(() async {
      final (parsed, account, existingCat, resolvedCatName, _) =
          await _parseAndResolve(rawText);

      var category = existingCat;
      category ??= await _db.into(_db.categories).insertReturning(
            CategoriesCompanion.insert(
              name: resolvedCatName,
              categoryType: parsed.transactionType.value,
              isSystem: const drift.Value(false),
              isArchived: const drift.Value(false),
            ),
          );

      return _transactionsService.createTransaction(
        transactionType: parsed.transactionType,
        accountId: account.id,
        categoryId: category.id,
        amount: parsed.amount,
        occurredOn: occurredOn,
        note: parsed.note,
        baseCurrency: baseCurrency,
      );
    });
  }

  Future<(ParsedQuickEntry, Account, Category?, String, bool)> _parseAndResolve(
    String rawText,
  ) async {
    final parsed = parseQuickEntryText(rawText);
    final account = await _resolveAccount(parsed.accountName);
    final (category, resolvedCatName, willCreate) =
        await _resolveCategory(parsed.categoryName, parsed.transactionType);
    return (parsed, account, category, resolvedCatName, willCreate);
  }

  Future<Account> _resolveAccount(String? accountName) async {
    if (accountName != null) {
      final account = await (_db.select(_db.accounts)
            ..where((t) => t.name.equals(accountName)))
          .getSingleOrNull();
      if (account == null) {
        throw ValidationError('找不到帳戶「$accountName」。');
      }
      if (account.isArchived) {
        throw ValidationError('帳戶「$accountName」已封存，無法記帳。');
      }
      return account;
    }

    final defaultAccount = await (_db.select(_db.accounts)
          ..where(
            (t) => t.isArchived.equals(false) & t.isDefault.equals(true),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)])
          ..limit(1))
        .getSingleOrNull();
    if (defaultAccount != null) {
      return defaultAccount;
    }

    final firstActive = await (_db.select(_db.accounts)
          ..where((t) => t.isArchived.equals(false))
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)])
          ..limit(1))
        .getSingleOrNull();
    if (firstActive == null) {
      throw const ValidationError('尚未建立可用帳戶，請先前往「帳戶」新增至少一個帳戶。');
    }
    return firstActive;
  }

  Future<(Category?, String, bool)> _resolveCategory(
    String? categoryName,
    TransactionType txType,
  ) async {
    final targetName = categoryName ?? '其他';
    if (targetName.length > 60) {
      throw const ValidationError('分類名稱不可超過 60 個字元。');
    }

    final existing = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(txType.value) &
                t.name.equals(targetName),
          ))
        .getSingleOrNull();
    if (existing != null) {
      if (existing.isArchived) {
        throw ValidationError('分類「$targetName」已封存，請先恢復或改用其他分類。');
      }
      return (existing, existing.name, false);
    }

    return (null, targetName, true);
  }
}
