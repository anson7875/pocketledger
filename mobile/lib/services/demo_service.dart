import 'dart:math' as math;

import 'package:decimal/decimal.dart';

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/fx.dart';
import '../domain/overview.dart';
import '../domain/splitting.dart';
import 'accounts_service.dart';
import 'budget_service.dart';
import 'categories_service.dart';
import 'fx_service.dart';
import 'groups_service.dart';
import 'merchant_rules_service.dart';
import 'recurring_service.dart';
import 'settlements_service.dart';
import 'transactions_service.dart';

class DemoResetSummary {
  const DemoResetSummary({
    required this.accountsCreated,
    required this.transactionsCreated,
    required this.groupsCreated,
    required this.groupExpensesCreated,
    required this.settlementsCreated,
    required this.currency,
    required this.month,
  });

  final int accountsCreated;
  final int transactionsCreated;
  final int groupsCreated;
  final int groupExpensesCreated;
  final int settlementsCreated;
  final String currency;
  final String month;
}

class ClearResetSummary {
  const ClearResetSummary({required this.categoriesSeeded});

  final int categoriesSeeded;
}

class DemoService {
  DemoService(
    this._db,
    this._categoriesService,
    this._merchantRulesService,
    this._fxService,
    this._accountsService,
    this._transactionsService,
    this._groupsService,
    this._settlementsService,
    this._recurringService,
    this._budgetService,
  );

  final AppDatabase _db;
  final CategoriesService _categoriesService;
  final MerchantRulesService _merchantRulesService;
  final FxService _fxService;
  final AccountsService _accountsService;
  final TransactionsService _transactionsService;
  final GroupsService _groupsService;
  final SettlementsService _settlementsService;
  final RecurringService _recurringService;
  final BudgetService _budgetService;

  DateTime _monthDay(DateTime today, int day) {
    return DateTime(today.year, today.month, math.min(day, today.day));
  }

  Future<void> _clearAllLedgerData() async {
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
    });
    await _budgetService.clearMonthlyBudget();
  }

  Future<ClearResetSummary> clearAllDataToDefault({
    String defaultCurrency = 'HKD',
  }) async {
    await _clearAllLedgerData();
    final seeded = await _categoriesService.seedDefaultCategories();
    await _merchantRulesService.seedDefaultMerchantRules();
    await _fxService.seedDefaultExchangeRates(baseCurrency: defaultCurrency);
    await _accountsService.seedStarterAccountIfEmpty(
      defaultCurrency: defaultCurrency,
    );
    return ClearResetSummary(categoriesSeeded: seeded);
  }

  Future<DemoResetSummary> resetAndLoadDemoData({
    String currency = 'HKD',
    DateTime? referenceDate,
  }) async {
    final now = referenceDate ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monthKey = formatMonthKey(today.year, today.month);
    final cleanedCurrency = normalizeCurrency(
      currency.trim().isEmpty ? 'HKD' : currency,
    );

    await _clearAllLedgerData();
    await _categoriesService.seedDefaultCategories();
    await _merchantRulesService.seedDefaultMerchantRules();
    await _fxService.seedDefaultExchangeRates(baseCurrency: cleanedCurrency);

    final cats = await _categoriesService.listCategories(includeArchived: true);
    final catMap = <(String, String), int>{
      for (final c in cats) (c.categoryType, c.name): c.id,
    };

    final cash = await _accountsService.createAccount(
      name: '現金錢包',
      accountType: AccountType.cash,
      initialBalance: Decimal.parse('1200.00'),
      currency: cleanedCurrency,
      isDefault: true,
    );
    final bank = await _accountsService.createAccount(
      name: '恆生銀行',
      accountType: AccountType.bank,
      initialBalance: Decimal.parse('28500.00'),
      currency: cleanedCurrency,
    );
    final ewallet = await _accountsService.createAccount(
      name: 'PayMe 電子錢包',
      accountType: AccountType.eWallet,
      initialBalance: Decimal.parse('1600.00'),
      currency: cleanedCurrency,
    );
    final credit = await _accountsService.createAccount(
      name: '滙豐信用卡',
      accountType: AccountType.creditCard,
      initialBalance: Decimal.parse('0.00'),
      currency: cleanedCurrency,
    );

    final salaryCatId = catMap[(CategoryType.income.value, '薪資')]!;
    final foodCatId = catMap[(CategoryType.expense.value, '餐飲')]!;
    final transportCatId = catMap[(CategoryType.expense.value, '交通')]!;
    final dailyCatId = catMap[(CategoryType.expense.value, '日用')]!;
    final funCatId = catMap[(CategoryType.expense.value, '娛樂')]!;

    await _transactionsService.createTransaction(
      transactionType: TransactionType.income,
      accountId: bank.id,
      categoryId: salaryCatId,
      amount: Decimal.parse('26500.00'),
      occurredOn: _monthDay(today, 1),
      note: '月薪入帳',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: cash.id,
      categoryId: foodCatId,
      amount: Decimal.parse('68.00'),
      occurredOn: _monthDay(today, 3),
      note: '茶餐廳午餐',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: ewallet.id,
      categoryId: transportCatId,
      amount: Decimal.parse('420.00'),
      occurredOn: _monthDay(today, 4),
      note: '港鐵月票儲值',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: credit.id,
      categoryId: dailyCatId,
      amount: Decimal.parse('235.50'),
      occurredOn: _monthDay(today, 6),
      note: '超市日用品',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: credit.id,
      categoryId: funCatId,
      amount: Decimal.parse('190.00'),
      occurredOn: _monthDay(today, 8),
      note: '週末電影票',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: cash.id,
      categoryId: foodCatId,
      amount: Decimal.parse('54.00'),
      occurredOn: _monthDay(today, 10),
      note: '咖啡與麵包',
      baseCurrency: cleanedCurrency,
    );
    await _transactionsService.createTransaction(
      transactionType: TransactionType.transfer,
      accountId: bank.id,
      toAccountId: credit.id,
      amount: Decimal.parse('425.50'),
      occurredOn: _monthDay(today, 11),
      note: '銀行轉帳清繳信用卡',
      baseCurrency: cleanedCurrency,
    );

    final group = await _groupsService.createGroup(
      name: '西貢週末聚餐',
      selfName: '我',
      memberNames: const ['阿明', '嘉欣'],
      currency: cleanedCurrency,
    );
    final membersByName = {
      for (final m in group.members) m.name: m.id,
    };
    final selfId = membersByName['我']!;
    final mingId = membersByName['阿明']!;
    final kayanId = membersByName['嘉欣']!;

    await _groupsService.createGroupExpense(
      group.id,
      payerMemberId: selfId,
      description: '海鮮晚餐',
      totalAmount: Decimal.parse('900.00'),
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: mingId),
        SplitInput(memberId: kayanId),
      ],
      occurredOn: _monthDay(today, 12),
      syncPersonalShare: true,
      personalAccountId: bank.id,
      personalCategoryId: foodCatId,
      baseCurrency: cleanedCurrency,
    );
    await _groupsService.createGroupExpense(
      group.id,
      payerMemberId: mingId,
      description: '的士車資',
      totalAmount: Decimal.parse('180.00'),
      splitMode: SplitMode.equal,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId),
        SplitInput(memberId: mingId),
        SplitInput(memberId: kayanId),
      ],
      occurredOn: _monthDay(today, 12),
      syncPersonalShare: true,
      personalAccountId: cash.id,
      personalCategoryId: transportCatId,
      baseCurrency: cleanedCurrency,
    );
    await _groupsService.createGroupExpense(
      group.id,
      payerMemberId: kayanId,
      description: '飲品與甜品',
      totalAmount: Decimal.parse('240.00'),
      splitMode: SplitMode.shares,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: selfId, shares: Decimal.fromInt(1)),
        SplitInput(memberId: mingId, shares: Decimal.fromInt(1)),
        SplitInput(memberId: kayanId, shares: Decimal.fromInt(2)),
      ],
      occurredOn: _monthDay(today, 13),
      syncPersonalShare: false,
      baseCurrency: cleanedCurrency,
    );

    await _settlementsService.createSettlementRecord(
      group.id,
      fromMemberId: mingId,
      toMemberId: selfId,
      amount: Decimal.parse('150.00'),
      settledOn: today,
      note: 'PayMe 先還部分款項',
    );

    final nextMonthYear = today.month == 12 ? today.year + 1 : today.year;
    final nextMonthNum = today.month == 12 ? 1 : today.month + 1;
    await _recurringService.createRecurringRule(
      name: '每月發薪',
      transactionType: TransactionType.income,
      accountId: bank.id,
      categoryId: salaryCatId,
      amount: Decimal.parse('26500.00'),
      frequency: RecurringFrequency.monthlyNthWeekday,
      weekday: 0,
      nthWeekday: 1,
      startOn: DateTime(nextMonthYear, nextMonthNum, 1),
      baseCurrency: cleanedCurrency,
    );
    await _budgetService.setMonthlyBudget(Decimal.parse('8000.00'));

    return DemoResetSummary(
      accountsCreated: 4,
      transactionsCreated: 9,
      groupsCreated: 1,
      groupExpensesCreated: 3,
      settlementsCreated: 1,
      currency: cleanedCurrency,
      month: monthKey,
    );
  }
}
