import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/domain/budget.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/services/accounts_service.dart';
import 'package:pocketledger_mobile/services/budget_service.dart';
import 'package:pocketledger_mobile/services/categories_service.dart';
import 'package:pocketledger_mobile/services/fx_service.dart';
import 'package:pocketledger_mobile/services/overview_service.dart';
import 'package:pocketledger_mobile/services/recurring_service.dart';
import 'package:pocketledger_mobile/services/transactions_service.dart';

void main() {
  late AppDatabase db;
  late FxService fxService;
  late AccountsService accountsService;
  late CategoriesService categoriesService;
  late TransactionsService txService;
  late RecurringService recurringService;
  late BudgetService budgetService;
  late OverviewService overviewService;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    fxService = FxService(db);
    accountsService = AccountsService(db, fxService);
    categoriesService = CategoriesService(db);
    txService = TransactionsService(db, fxService);
    recurringService = RecurringService(db, fxService);
    budgetService = BudgetService(db);
    overviewService = OverviewService(accountsService, txService, budgetService);

    await categoriesService.seedDefaultCategories();
    await fxService.seedDefaultExchangeRates();
    await accountsService.seedStarterAccountIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  test('recurring rules materialize due transactions idempotently', () async {
    final cashId = (await accountsService.listAccounts()).first.id;
    final expCatId = (await categoriesService.listCategories(
      categoryType: CategoryType.expense,
    ))
        .first
        .id;

    final created = await recurringService.createRecurringRule(
      name: '每月電話費',
      transactionType: TransactionType.expense,
      accountId: cashId,
      categoryId: expCatId,
      amount: Decimal.parse('128.00'),
      frequency: RecurringFrequency.monthlyDay,
      dayOfMonth: 5,
      startOn: DateTime(2026, 10, 1),
      autoProcessAsOf: DateTime(2026, 12, 8),
    );

    // Due on 2026-10-05, 2026-11-05, 2026-12-05 -> 3 transactions, nextRun = 2027-01-05
    expect(created.nextRunOn, DateTime(2027, 1, 5));
    final allTxs = await txService.listTransactions();
    expect(allTxs.length, 3);

    // Re-running is idempotent
    final secondRun = await recurringService.processDueRecurringRules(
      asOf: DateTime(2026, 12, 8),
    );
    expect(secondRun, 0);

    // Pausing stops future execution
    await recurringService.toggleRecurringRule(created.id, isActive: false);
    final afterPause = await recurringService.processDueRecurringRules(
      asOf: DateTime(2027, 2, 10),
    );
    expect(afterPause, 0);
  });

  test('monthly budget persists and computes status in OverviewService',
      () async {
    final cashId = (await accountsService.listAccounts()).first.id;
    final expCatId = (await categoriesService.listCategories(
      categoryType: CategoryType.expense,
    ))
        .first
        .id;

    await budgetService.setMonthlyBudget(Decimal.parse('1000.00'));
    await txService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: cashId,
      categoryId: expCatId,
      amount: Decimal.parse('850.00'),
      occurredOn: DateTime(2026, 12, 5),
      note: '本月採購',
    );

    final overview = await overviewService.getMonthlyOverview(
      month: '2026-12',
      currency: 'HKD',
    );
    expect(overview.budgetSummary, isNotNull);
    expect(formatMoneyString(overview.budgetSummary!.budgetAmount), '1000.00');
    expect(formatMoneyString(overview.budgetSummary!.remainingAmount), '150.00');
    expect(overview.budgetSummary!.status, BudgetStatus.warning);

    await budgetService.clearMonthlyBudget();
    final clearedOverview = await overviewService.getMonthlyOverview(
      month: '2026-12',
      currency: 'HKD',
    );
    expect(clearedOverview.budgetSummary, isNull);
  });
}
