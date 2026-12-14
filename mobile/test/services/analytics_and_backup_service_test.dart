import 'dart:convert';
import 'dart:io';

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
import 'package:pocketledger_mobile/services/analytics_service.dart';
import 'package:pocketledger_mobile/services/backup_service.dart';
import 'package:pocketledger_mobile/services/budget_service.dart';
import 'package:pocketledger_mobile/services/categories_service.dart';
import 'package:pocketledger_mobile/services/demo_service.dart';
import 'package:pocketledger_mobile/services/fx_service.dart';
import 'package:pocketledger_mobile/services/groups_service.dart';
import 'package:pocketledger_mobile/services/merchant_rules_service.dart';
import 'package:pocketledger_mobile/services/recurring_service.dart';
import 'package:pocketledger_mobile/services/settlements_service.dart';
import 'package:pocketledger_mobile/services/transactions_service.dart';

void main() {
  late AppDatabase db;
  late FxService fxService;
  late AccountsService accountsService;
  late CategoriesService categoriesService;
  late MerchantRulesService rulesService;
  late TransactionsService txService;
  late GroupsService groupsService;
  late SettlementsService settlementsService;
  late RecurringService recurringService;
  late BudgetService budgetService;
  late AnalyticsService analyticsService;
  late BackupService backupService;
  late DemoService demoService;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    fxService = FxService(db);
    accountsService = AccountsService(db, fxService);
    categoriesService = CategoriesService(db);
    rulesService = MerchantRulesService(db);
    txService = TransactionsService(db, fxService);
    groupsService = GroupsService(db, fxService);
    settlementsService = SettlementsService(db, groupsService);
    recurringService = RecurringService(db, fxService);
    budgetService = BudgetService(db);
    analyticsService = AnalyticsService(db, fxService);
    backupService = BackupService(db);
    demoService = DemoService(
      db,
      categoriesService,
      rulesService,
      fxService,
      accountsService,
      txService,
      groupsService,
      settlementsService,
      recurringService,
      budgetService,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('demo load, analytics overview, annual summary, and v1 backup round-trip',
      () async {
    final today = DateTime(2026, 12, 8);
    final demo = await demoService.resetAndLoadDemoData(
      currency: 'HKD',
      referenceDate: today,
    );
    expect(demo.accountsCreated, 4);
    expect(demo.transactionsCreated, 9);
    expect(demo.groupsCreated, 1);

    final analytics = await analyticsService.getAnalyticsOverview(
      months: 6,
      baseCurrency: 'HKD',
      today: today,
    );
    expect(analytics.netWorth.points.length, 6);
    expect(analytics.monthlyComparison.points.length, 6);

    final annual = await analyticsService.getAnnualSummary(
      year: 2026,
      baseCurrency: 'HKD',
      today: today,
    );
    expect(annual.year, 2026);
    expect(annual.totalIncome, greaterThan(zeroMoney));
    expect(annual.totalExpenses, greaterThan(zeroMoney));

    final exportedJson = await backupService.exportBackupJson(currency: 'HKD');
    final decoded = jsonDecode(exportedJson) as Map<String, dynamic>;
    expect(decoded['schema_version'], 1);
    expect(decoded['monthly_budget'], '8000.00');
    expect((decoded['recurring_rules'] as List).length, 1);

    // Clear database, then restore exported JSON cleanly
    await demoService.clearAllDataToDefault();
    final clearedTxs = await txService.listTransactions();
    expect(clearedTxs, isEmpty);

    final restored = await backupService.restoreBackupJson(exportedJson);
    expect(restored.accountsRestored, 4);
    expect(restored.transactionsRestored, 9);
    expect(restored.groupsRestored, 1);
    expect(restored.groupExpensesRestored, 3);
    expect(restored.settlementsRestored, 1);
    expect(restored.recurringRulesRestored, 1);
    expect(await budgetService.getMonthlyBudget(), Decimal.parse('8000.00'));
  });

  test('backup restore strictly rejects floats and rolls back on broken FK',
      () async {
    await demoService.resetAndLoadDemoData(referenceDate: DateTime(2026, 12, 8));
    final goodPayload = await backupService.exportBackupPayload();

    // Float rejection check
    final badFloatPayload = Map<String, Object?>.of(goodPayload);
    badFloatPayload['monthly_budget'] = 123.45;
    await expectLater(
      backupService.restoreBackupPayload(badFloatPayload),
      throwsA(isA<ValidationError>()),
    );

    // Invalid FK leaves existing data intact
    final badFkPayload = Map<String, Object?>.of(goodPayload);
    badFkPayload['group_members'] = [
      {'id': 1, 'group_id': 999999, 'name': 'ghost', 'is_self': false},
    ];
    await expectLater(
      backupService.restoreBackupPayload(badFkPayload),
      throwsA(isA<ValidationError>()),
    );
    expect((await accountsService.listAccounts()).length, 4);
  });

  test('restores Python-exported v1 demo backup with 100% schema and Decimal parity',
      () async {
    final direct = File('../shared/test_vectors/backup_v1_demo.json');
    final fallback = File('shared/test_vectors/backup_v1_demo.json');
    final vectorFile = direct.existsSync() ? direct : fallback;
    final rawPyJson = vectorFile.readAsStringSync();
    final pyPayload = jsonDecode(rawPyJson) as Map<String, dynamic>;

    final restored = await backupService.restoreBackupJson(rawPyJson);
    expect(restored.categoriesRestored, (pyPayload['categories'] as List).length);
    expect(restored.accountsRestored, (pyPayload['accounts'] as List).length);
    expect(
      restored.transactionsRestored,
      (pyPayload['transactions'] as List).length,
    );
    expect(restored.groupsRestored, (pyPayload['split_groups'] as List).length);
    expect(
      restored.groupExpensesRestored,
      (pyPayload['group_expenses'] as List).length,
    );
    expect(
      restored.settlementsRestored,
      (pyPayload['settlement_records'] as List).length,
    );
    expect(
      restored.recurringRulesRestored,
      (pyPayload['recurring_rules'] as List).length,
    );
    expect(
      restored.merchantRulesRestored,
      (pyPayload['merchant_category_rules'] as List).length,
    );
    expect(
      restored.exchangeRatesRestored,
      (pyPayload['exchange_rates'] as List).length,
    );
    expect(await budgetService.getMonthlyBudget(), Decimal.parse('8000.00'));

    final flutterReExported = jsonDecode(
      await backupService.exportBackupJson(currency: 'HKD'),
    ) as Map<String, dynamic>;
    expect(flutterReExported['schema_version'], pyPayload['schema_version']);
    expect(flutterReExported['currency'], pyPayload['currency']);
    expect(flutterReExported['monthly_budget'], pyPayload['monthly_budget']);
    for (final key in [
      'categories',
      'accounts',
      'split_groups',
      'group_members',
      'group_expenses',
      'expense_splits',
      'settlement_records',
      'recurring_rules',
      'merchant_category_rules',
      'exchange_rates',
      'transactions',
    ]) {
      expect(
        (flutterReExported[key] as List).length,
        (pyPayload[key] as List).length,
        reason: 'Table $key length mismatch between Python and Flutter backup',
      );
    }
  });

  test('multi-currency split v1 backup round-trip and legacy backfill', () async {
    await categoriesService.seedDefaultCategories();
    await fxService.seedDefaultExchangeRates();
    await accountsService.seedStarterAccountIfEmpty();

    final grp = await groupsService.createGroup(
      name: '大阪旅行',
      memberNames: ['小美'],
      currency: 'HKD',
    );
    final selfId = grp.members.firstWhere((m) => m.isSelf).id;
    final friendId = grp.members.firstWhere((m) => m.name == '小美').id;

    final created = await groupsService.createGroupExpense(
      grp.id,
      payerMemberId: selfId,
      description: '環球影城門票',
      totalAmount: Decimal.parse('10000.00'),
      currency: 'JPY',
      fxRate: Decimal.parse('0.052500'),
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: friendId),
      ],
      occurredOn: DateTime(2026, 12, 10),
    );

    final payload = await backupService.exportBackupPayload(currency: 'HKD');
    final exportedExps = payload['group_expenses'] as List<dynamic>;
    final expMap = exportedExps.first as Map<String, dynamic>;
    expect(expMap['currency'], 'JPY');
    expect(expMap['fx_rate'], '0.052500');
    expect(expMap['group_amount'], '525.00');

    final exportedSplits = payload['expense_splits'] as List<dynamic>;
    for (final sp in exportedSplits) {
      expect((sp as Map<String, dynamic>)['original_share_amount'], '5000.00');
    }

    // Round-trip restore
    final summary = await backupService.restoreBackupPayload(payload);
    expect(summary.groupExpensesRestored, 1);
    final restoredGroups = await groupsService.listGroups();
    final restoredDetail = await groupsService.getGroup(restoredGroups.first.id);
    expect(formatMoneyString(restoredDetail.totalSpent), '525.00');
    final restoredExp = restoredDetail.expenses.first;
    expect(restoredExp.currency, 'JPY');
    expect(formatRateString(restoredExp.fxRate), '0.052500');
    expect(formatMoneyString(restoredExp.groupAmount), '525.00');
    expect(
      restoredExp.splits
          .every((s) => formatMoneyString(s.originalShareAmount!) == '5000.00'),
      isTrue,
    );

    // Restore legacy v1 payload lacking fx_rate, group_amount, original_share_amount
    final legacyPayload = Map<String, Object?>.from(payload);
    final legacyExp = Map<String, Object?>.from(expMap)
      ..remove('fx_rate')
      ..remove('group_amount')
      ..['currency'] = 'HKD'
      ..['total_amount'] = formatMoneyString(created.groupAmount);
    final legacySplits = [
      for (final sp in exportedSplits)
        Map<String, Object?>.from(sp as Map<String, Object?>)
          ..remove('original_share_amount'),
    ];
    legacyPayload['group_expenses'] = [legacyExp];
    legacyPayload['expense_splits'] = legacySplits;

    await backupService.restoreBackupPayload(legacyPayload);
    final legacyGroups = await groupsService.listGroups();
    final legacyDetail = await groupsService.getGroup(legacyGroups.first.id);
    expect(
      formatRateString(legacyDetail.expenses.first.fxRate),
      '1.000000',
    );
    expect(
      formatMoneyString(legacyDetail.expenses.first.groupAmount),
      '525.00',
    );
    expect(
      legacyDetail.expenses.first.splits
          .every((s) => s.originalShareAmount == null),
      isTrue,
    );
  });
}
