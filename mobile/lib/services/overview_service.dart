import 'package:decimal/decimal.dart';

import '../domain/budget.dart';
import '../domain/enums.dart';
import '../domain/money.dart';
import '../domain/overview.dart';
import 'accounts_service.dart';
import 'budget_service.dart';
import 'transactions_service.dart';

class MonthlyOverviewView {
  const MonthlyOverviewView({
    required this.month,
    required this.prevMonth,
    required this.nextMonth,
    required this.currency,
    required this.totalAccountBalance,
    required this.totalIncome,
    required this.totalExpenses,
    required this.netCashFlow,
    required this.categoryBreakdown,
    required this.recentTransactions,
    this.budgetSummary,
  });

  final String month;
  final String prevMonth;
  final String nextMonth;
  final String currency;
  final Decimal totalAccountBalance;
  final Decimal totalIncome;
  final Decimal totalExpenses;
  final Decimal netCashFlow;
  final List<CategoryBreakdownItem> categoryBreakdown;
  final List<TransactionView> recentTransactions;
  final MonthlyBudgetSummary? budgetSummary;
}

class OverviewService {
  OverviewService(
    this._accountsService,
    this._transactionsService, [
    this._budgetService,
  ]);

  final AccountsService _accountsService;
  final TransactionsService _transactionsService;
  final BudgetService? _budgetService;

  Future<MonthlyOverviewView> getMonthlyOverview({
    String? month,
    String currency = 'HKD',
    int recentLimit = 8,
    DateTime? today,
  }) async {
    final (year, monthNum) = parseMonthParam(month, today: today);
    final monthKey = formatMonthKey(year, monthNum);

    final activeAccounts =
        await _accountsService.listAccounts(includeArchived: false);
    var totalAccountBalance = zeroMoney;
    for (final acct in activeAccounts) {
      totalAccountBalance += await _accountsService.convertBalanceToBase(
        balance: acct.balance,
        currency: acct.currency,
        baseCurrency: currency,
      );
    }
    totalAccountBalance = quantizeMoney(totalAccountBalance);

    final monthTxs = await _transactionsService.listTransactions(
      month: monthKey,
    );

    var totalIncome = zeroMoney;
    var totalExpenses = zeroMoney;
    final expenseRows = <CategoryBreakdownInput>[];

    for (final tx in monthTxs) {
      if (tx.transactionType == TransactionType.income) {
        totalIncome += tx.baseAmount;
      } else if (tx.transactionType == TransactionType.expense) {
        totalExpenses += tx.baseAmount;
        if (tx.categoryId != null) {
          expenseRows.add(
            CategoryBreakdownInput(
              categoryId: tx.categoryId!,
              categoryName: (tx.categoryName != null &&
                      tx.categoryName!.isNotEmpty)
                  ? tx.categoryName!
                  : '其他',
              amount: tx.baseAmount,
            ),
          );
        }
      }
    }

    totalIncome = quantizeMoney(totalIncome);
    totalExpenses = quantizeMoney(totalExpenses);
    final netCashFlow = quantizeMoney(totalIncome - totalExpenses);
    final breakdown = computeCategoryBreakdown(expenseRows, totalExpenses);

    final configuredBudget = await _budgetService?.getMonthlyBudget();
    final budgetSummary = configuredBudget != null
        ? computeBudgetSummary(configuredBudget, totalExpenses)
        : null;

    return MonthlyOverviewView(
      month: monthKey,
      prevMonth: shiftMonth(year, monthNum, -1),
      nextMonth: shiftMonth(year, monthNum, 1),
      currency: currency,
      totalAccountBalance: totalAccountBalance,
      totalIncome: totalIncome,
      totalExpenses: totalExpenses,
      netCashFlow: netCashFlow,
      categoryBreakdown: breakdown,
      recentTransactions: monthTxs.take(recentLimit).toList(),
      budgetSummary: budgetSummary,
    );
  }
}
