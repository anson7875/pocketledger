import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/fx.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/splitting.dart';
import 'package:pocketledger_mobile/services/accounts_service.dart';
import 'package:pocketledger_mobile/services/categories_service.dart';
import 'package:pocketledger_mobile/services/fx_service.dart';
import 'package:pocketledger_mobile/services/groups_service.dart';
import 'package:pocketledger_mobile/services/settlements_service.dart';
import 'package:pocketledger_mobile/services/transactions_service.dart';

void main() {
  late AppDatabase db;
  late FxService fxService;
  late AccountsService accountsService;
  late CategoriesService categoriesService;
  late TransactionsService txService;
  late GroupsService groupsService;
  late SettlementsService settlementsService;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    fxService = FxService(db);
    accountsService = AccountsService(db, fxService);
    categoriesService = CategoriesService(db);
    txService = TransactionsService(db, fxService);
    groupsService = GroupsService(db, fxService);
    settlementsService = SettlementsService(db, groupsService);

    await categoriesService.seedDefaultCategories();
    await fxService.seedDefaultExchangeRates();
    await accountsService.seedStarterAccountIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  test('group CRUD, synced personal share, settlements, and member protection',
      () async {
    final accounts = await accountsService.listAccounts();
    final cashId = accounts.first.id;
    final expCats = await categoriesService.listCategories(
      categoryType: CategoryType.expense,
    );
    final foodCatId = expCats.first.id;

    final group = await groupsService.createGroup(
      name: '週末聚餐',
      memberNames: ['阿明', '嘉欣'],
      currency: 'HKD',
    );
    expect(group.members.length, 3);
    expect(group.members.first.isSelf, isTrue);

    final unusedMember = await groupsService.addMember(group.id, name: '小傑');
    final selfId = group.members.firstWhere((m) => m.isSelf).id;
    final mingId = group.members.firstWhere((m) => m.name == '阿明').id;
    final kayanId = group.members.firstWhere((m) => m.name == '嘉欣').id;

    // Delete unused member succeeds, deleting Self fails
    await groupsService.deleteMember(group.id, unusedMember.id);
    await expectLater(
      groupsService.deleteMember(group.id, selfId),
      throwsA(isA<ValidationError>()),
    );

    final exp = await groupsService.createGroupExpense(
      group.id,
      payerMemberId: selfId,
      description: '海鮮晚飯',
      totalAmount: Decimal.parse('900.00'),
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: mingId),
        SplitInput(memberId: kayanId),
      ],
      occurredOn: DateTime(2026, 12, 8),
      syncPersonalShare: true,
      personalAccountId: cashId,
      personalCategoryId: foodCatId,
    );
    expect(exp.syncedTransactionId, isNotNull);

    // Synced personal transaction equals self's share (300.00)
    final personalTxs = await txService.listTransactions();
    expect(personalTxs.length, 1);
    expect(formatMoneyString(personalTxs.first.amount), '300.00');
    expect(personalTxs.first.note, '[分帳] 海鮮晚飯');

    // Member in use cannot be deleted
    await expectLater(
      groupsService.deleteMember(group.id, mingId),
      throwsA(isA<ResourceInUseError>()),
    );

    // Update expense recalculates synced share atomically
    final updatedExp = await groupsService.updateGroupExpense(
      group.id,
      exp.id,
      totalAmount: Decimal.parse('600.00'),
      description: '簡餐晚飯',
      syncPersonalShare: true,
    );
    expect(updatedExp.syncedTransactionId, exp.syncedTransactionId);
    final updatedTx = await txService.getTransaction(exp.syncedTransactionId!);
    expect(formatMoneyString(updatedTx.amount), '200.00');
    expect(updatedTx.note, '[分帳] 簡餐晚飯');

    // Settlement plan before & after payment
    final beforeSettle = await settlementsService.getGroupSettlements(group.id);
    expect(beforeSettle.suggestedTransfers.length, 2);

    final rec = await settlementsService.createSettlementRecord(
      group.id,
      fromMemberId: mingId,
      toMemberId: selfId,
      amount: Decimal.parse('200.00'),
      note: 'PayMe 轉帳',
    );
    final afterSettle = await settlementsService.getGroupSettlements(group.id);
    expect(afterSettle.suggestedTransfers.length, 1);
    expect(afterSettle.suggestedTransfers.first.fromMemberId, kayanId);

    // Revert settlement restores plan
    await settlementsService.deleteSettlementRecord(group.id, rec.id);
    final reverted = await settlementsService.getGroupSettlements(group.id);
    expect(reverted.suggestedTransfers.length, 2);

    // Delete group cascades synced personal share transaction cleanly
    await groupsService.deleteGroup(group.id);
    expect(await groupsService.listGroups(), isEmpty);
    expect(await txService.listTransactions(), isEmpty);
  });

  test('multi-currency trip workflow, settlement plan, and synced personal share',
      () async {
    final accounts = await accountsService.listAccounts();
    final cashId = accounts.first.id;
    final expCats = await categoriesService.listCategories(
      categoryType: CategoryType.expense,
    );
    final foodCatId = expCats.first.id;

    await fxService.upsertExchangeRate(
      fromCurrency: 'JPY',
      toCurrency: 'HKD',
      rate: Decimal.parse('0.052000'),
      asOfDate: DateTime(2026, 12, 10),
      source: 'manual',
    );

    final group = await groupsService.createGroup(
      name: '東京之旅',
      memberNames: ['阿明', '嘉欣'],
      currency: 'HKD',
    );
    final selfId = group.members.firstWhere((m) => m.isSelf).id;
    final mingId = group.members.firstWhere((m) => m.name == '阿明').id;
    final kayanId = group.members.firstWhere((m) => m.name == '嘉欣').id;

    // 1. Pre-trip HKD flight paid by 我
    final flight = await groupsService.createGroupExpense(
      group.id,
      payerMemberId: selfId,
      description: '東京機票',
      totalAmount: Decimal.parse('3000.00'),
      currency: 'HKD',
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: mingId),
        SplitInput(memberId: kayanId),
      ],
      occurredOn: DateTime(2026, 12, 10),
      syncPersonalShare: true,
      personalAccountId: cashId,
      personalCategoryId: foodCatId,
    );
    expect(formatRateString(flight.fxRate), '1.000000');
    expect(formatMoneyString(flight.groupAmount), '3000.00');
    expect(flight.groupCurrency, 'HKD');
    expect(flight.splits.every((s) => s.originalShareAmount == null), isTrue);

    // 2. Tokyo dinner in JPY (auto-resolves 0.052000 -> HKD 624.00)
    final dinner = await groupsService.createGroupExpense(
      group.id,
      payerMemberId: mingId,
      description: '銀座燒肉',
      totalAmount: Decimal.parse('12000.00'),
      currency: 'JPY',
      splitMode: SplitMode.exact,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId, exactAmount: Decimal.parse('5000.00')),
        SplitInput(memberId: mingId, exactAmount: Decimal.parse('4000.00')),
        SplitInput(memberId: kayanId, exactAmount: Decimal.parse('3000.00')),
      ],
      occurredOn: DateTime(2026, 12, 10),
      syncPersonalShare: true,
      personalAccountId: cashId,
      personalCategoryId: foodCatId,
    );
    expect(dinner.currency, 'JPY');
    expect(formatRateString(dinner.fxRate), '0.052000');
    expect(formatMoneyString(dinner.groupAmount), '624.00');
    final dinnerSplits = {for (final s in dinner.splits) s.memberId: s};
    expect(
      formatMoneyString(dinnerSplits[selfId]!.originalShareAmount!),
      '5000.00',
    );
    expect(formatMoneyString(dinnerSplits[selfId]!.shareAmount), '260.00');
    expect(formatMoneyString(dinnerSplits[mingId]!.shareAmount), '208.00');
    expect(formatMoneyString(dinnerSplits[kayanId]!.shareAmount), '156.00');

    // Synced personal transaction must be recorded in group currency (HKD 260.00)
    final syncedDinnerTx =
        await txService.getTransaction(dinner.syncedTransactionId!);
    expect(formatMoneyString(syncedDinnerTx.amount), '260.00');
    expect(syncedDinnerTx.currency, 'HKD');
    expect(formatRateString(syncedDinnerTx.fxRate), '1.000000');
    expect(formatMoneyString(syncedDinnerTx.baseAmount), '260.00');

    // 3. USD eSIM with explicit bank-billed groupAmount override (HKD 315.00 for USD 40.00)
    final esim = await groupsService.createGroupExpense(
      group.id,
      payerMemberId: kayanId,
      description: '日本 eSIM 卡',
      totalAmount: Decimal.parse('40.00'),
      currency: 'USD',
      groupAmount: Decimal.parse('315.00'),
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: mingId),
        SplitInput(memberId: kayanId),
      ],
      occurredOn: DateTime(2026, 12, 10),
    );
    expect(formatMoneyString(esim.groupAmount), '315.00');
    expect(formatRateString(esim.fxRate), '7.875000');

    // Updating description preserves explicit groupAmount and original JPY splits
    final patchedEsim = await groupsService.updateGroupExpense(
      group.id,
      esim.id,
      description: '東京旅遊 eSIM 卡',
    );
    expect(formatMoneyString(patchedEsim.groupAmount), '315.00');
    expect(formatRateString(patchedEsim.fxRate), '7.875000');

    final patchedDinner = await groupsService.updateGroupExpense(
      group.id,
      dinner.id,
      description: '銀座和牛燒肉',
    );
    final patchedDinnerSelf =
        patchedDinner.splits.firstWhere((s) => s.memberId == selfId);
    expect(
      formatMoneyString(patchedDinnerSelf.originalShareAmount!),
      '5000.00',
    );
    expect(formatMoneyString(patchedDinnerSelf.shareAmount), '260.00');

    // Verify listGroups, getGroup, and getGroupSettlements in HKD
    final summaries = await groupsService.listGroups();
    expect(formatMoneyString(summaries.first.totalSpent), '3939.00');

    final detail = await groupsService.getGroup(group.id);
    expect(formatMoneyString(detail.totalSpent), '3939.00');

    final overview = await settlementsService.getGroupSettlements(group.id);
    expect(overview.currency, 'HKD');
    expect(formatMoneyString(overview.totalSpent), '3939.00');
    final balMap = {
      for (final b in overview.balances) b.memberId: b.netBalance,
    };
    expect(formatMoneyString(balMap[selfId]!), '1635.00');
    expect(formatMoneyString(balMap[mingId]!), '-689.00');
    expect(formatMoneyString(balMap[kayanId]!), '-946.00');
    expect(overview.suggestedTransfers.length, 2);
  });

  test('Drift v2 -> v3 upgrade adds multi-currency columns and backfills data',
      () async {
    final migratedDb = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('''
            CREATE TABLE split_groups (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              currency TEXT NOT NULL DEFAULT 'HKD',
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE group_members (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              group_id INTEGER NOT NULL,
              name TEXT NOT NULL,
              is_self INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0,
              UNIQUE (group_id, name)
            );
            CREATE TABLE group_expenses (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              group_id INTEGER NOT NULL,
              payer_member_id INTEGER NOT NULL,
              description TEXT NOT NULL,
              total_amount TEXT NOT NULL,
              currency TEXT NOT NULL DEFAULT 'HKD',
              split_mode TEXT NOT NULL,
              rounding_mode TEXT NOT NULL DEFAULT 'integer',
              occurred_on TEXT NOT NULL,
              sync_uuid TEXT NOT NULL DEFAULT '',
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE expense_splits (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              group_expense_id INTEGER NOT NULL,
              member_id INTEGER NOT NULL,
              share_amount TEXT NOT NULL,
              share_weight TEXT,
              UNIQUE (group_expense_id, member_id)
            );
            CREATE TABLE settlement_records (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              group_id INTEGER NOT NULL,
              from_member_id INTEGER NOT NULL,
              to_member_id INTEGER NOT NULL,
              amount TEXT NOT NULL,
              currency TEXT NOT NULL DEFAULT 'HKD',
              settled_on TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT '',
              created_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE accounts (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              account_type TEXT NOT NULL,
              currency TEXT NOT NULL DEFAULT 'HKD',
              initial_balance TEXT NOT NULL DEFAULT '0.00',
              is_default INTEGER NOT NULL DEFAULT 0,
              is_archived INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE categories (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              category_type TEXT NOT NULL,
              is_system INTEGER NOT NULL DEFAULT 0,
              is_archived INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE transactions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              transaction_type TEXT NOT NULL,
              account_id INTEGER NOT NULL,
              to_account_id INTEGER,
              category_id INTEGER,
              amount TEXT NOT NULL,
              currency TEXT NOT NULL DEFAULT 'HKD',
              fx_rate TEXT NOT NULL DEFAULT '1.000000',
              base_amount TEXT,
              to_amount TEXT,
              occurred_on TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT '',
              source_group_expense_id INTEGER UNIQUE,
              recurring_rule_id INTEGER,
              receipt_fingerprint TEXT,
              source_shared_expense_key TEXT UNIQUE,
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            );
            INSERT INTO split_groups (id, name, currency) VALUES (1, '西貢聚餐', 'HKD');
            INSERT INTO group_members (id, group_id, name, is_self)
              VALUES (1, 1, '我', 1), (2, 1, '阿明', 0);
            INSERT INTO group_expenses
              (id, group_id, payer_member_id, description, total_amount, currency, split_mode, rounding_mode, occurred_on, sync_uuid)
              VALUES (1, 1, 1, '海鮮午餐', '300.00', 'HKD', 'equal', 'integer', '2026-12-01', 'uuid-legacy-1');
            INSERT INTO expense_splits (id, group_expense_id, member_id, share_amount, share_weight)
              VALUES (1, 1, 1, '150.00', NULL), (2, 1, 2, '150.00', NULL);
            PRAGMA user_version = 2;
          ''');
        },
      ),
    );
    try {
      final upgradedGroups = GroupsService(migratedDb, FxService(migratedDb));
      final detail = await upgradedGroups.getGroup(1);
      expect(formatMoneyString(detail.totalSpent), '300.00');
      expect(detail.expenses.length, 1);
      expect(formatRateString(detail.expenses.first.fxRate), '1.000000');
      expect(formatMoneyString(detail.expenses.first.groupAmount), '300.00');
      expect(
        detail.expenses.first.splits
            .every((s) => s.originalShareAmount == null),
        isTrue,
      );

      final settlements = SettlementsService(migratedDb, upgradedGroups);
      final overview = await settlements.getGroupSettlements(1);
      expect(formatMoneyString(overview.totalSpent), '300.00');
      expect(overview.suggestedTransfers.length, 1);
      expect(
        formatMoneyString(overview.suggestedTransfers.first.amount),
        '150.00',
      );
    } finally {
      await migratedDb.close();
    }
  });
}
