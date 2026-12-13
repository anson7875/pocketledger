import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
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
}
