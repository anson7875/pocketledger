import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/overview.dart';
import '../services/accounts_service.dart';
import '../services/categories_service.dart';
import '../services/fx_lookup_service.dart';
import '../services/overview_service.dart';
import '../services/quick_entry_service.dart';
import '../services/settings_service.dart';
import '../services/transactions_service.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final categoriesServiceProvider = Provider<CategoriesService>((ref) {
  return CategoriesService(ref.watch(databaseProvider));
});

final fxLookupServiceProvider = Provider<FxLookupService>((ref) {
  return FxLookupService(ref.watch(databaseProvider));
});

final accountsServiceProvider = Provider<AccountsService>((ref) {
  return AccountsService(
    ref.watch(databaseProvider),
    ref.watch(fxLookupServiceProvider),
  );
});

final transactionsServiceProvider = Provider<TransactionsService>((ref) {
  return TransactionsService(
    ref.watch(databaseProvider),
    ref.watch(fxLookupServiceProvider),
  );
});

final overviewServiceProvider = Provider<OverviewService>((ref) {
  return OverviewService(
    ref.watch(accountsServiceProvider),
    ref.watch(transactionsServiceProvider),
  );
});

final quickEntryServiceProvider = Provider<QuickEntryService>((ref) {
  return QuickEntryService(
    ref.watch(databaseProvider),
    ref.watch(transactionsServiceProvider),
  );
});

final settingsServiceProvider = Provider<SettingsService>((ref) {
  return SettingsService(ref.watch(databaseProvider));
});

/// Incremented whenever local SQLite data changes to refresh reactive providers.
final ledgerRevisionProvider = StateProvider<int>((ref) => 0);

void bumpLedgerRevision(WidgetRef ref) {
  ref.read(ledgerRevisionProvider.notifier).state++;
}

final selectedMonthProvider = StateProvider<String>((ref) {
  final now = DateTime.now();
  return formatMonthKey(now.year, now.month);
});

final defaultCurrencyProvider = StateProvider<String>((ref) => 'HKD');

final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);

final activeTabProvider = StateProvider<int>((ref) => 0);

final showArchivedAccountsProvider = StateProvider<bool>((ref) => false);

final showArchivedCategoriesProvider = StateProvider<bool>((ref) => false);

class TransactionsFilter {
  const TransactionsFilter({
    this.transactionType,
    this.accountId,
    this.categoryId,
  });

  final TransactionType? transactionType;
  final int? accountId;
  final int? categoryId;

  TransactionsFilter copyWith({
    TransactionType? transactionType,
    bool clearTransactionType = false,
    int? accountId,
    bool clearAccountId = false,
    int? categoryId,
    bool clearCategoryId = false,
  }) {
    return TransactionsFilter(
      transactionType: clearTransactionType
          ? null
          : (transactionType ?? this.transactionType),
      accountId: clearAccountId ? null : (accountId ?? this.accountId),
      categoryId: clearCategoryId ? null : (categoryId ?? this.categoryId),
    );
  }
}

final transactionsFilterProvider =
    StateProvider<TransactionsFilter>((ref) => const TransactionsFilter());

final monthlyOverviewProvider = FutureProvider<MonthlyOverviewView>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final month = ref.watch(selectedMonthProvider);
  final currency = ref.watch(defaultCurrencyProvider);
  final service = ref.watch(overviewServiceProvider);
  return service.getMonthlyOverview(month: month, currency: currency);
});

final accountsProvider = FutureProvider<List<AccountSummary>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final includeArchived = ref.watch(showArchivedAccountsProvider);
  final service = ref.watch(accountsServiceProvider);
  return service.listAccounts(includeArchived: includeArchived);
});

final activeAccountsProvider =
    FutureProvider<List<AccountSummary>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final service = ref.watch(accountsServiceProvider);
  return service.listAccounts(includeArchived: false);
});

final transactionsProvider =
    FutureProvider<List<TransactionView>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final month = ref.watch(selectedMonthProvider);
  final filter = ref.watch(transactionsFilterProvider);
  final service = ref.watch(transactionsServiceProvider);
  return service.listTransactions(
    month: month,
    transactionType: filter.transactionType,
    accountId: filter.accountId,
    categoryId: filter.categoryId,
  );
});

final categoriesProvider = FutureProvider<List<Category>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final includeArchived = ref.watch(showArchivedCategoriesProvider);
  final service = ref.watch(categoriesServiceProvider);
  return service.listCategories(includeArchived: includeArchived);
});

final activeCategoriesProvider = FutureProvider<List<Category>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final service = ref.watch(categoriesServiceProvider);
  return service.listCategories(includeArchived: false);
});

/// Run idempotent startup seeding and hydrate persisted settings into Riverpod.
Future<void> bootstrapPocketLedger(ProviderContainer container) async {
  final settings = container.read(settingsServiceProvider);
  final categories = container.read(categoriesServiceProvider);
  final fxLookup = container.read(fxLookupServiceProvider);
  final accounts = container.read(accountsServiceProvider);

  final currency = await settings.getDefaultCurrency();
  final themeMode = await settings.getThemeMode();
  container.read(defaultCurrencyProvider.notifier).state = currency;
  container.read(themeModeProvider.notifier).state = themeMode;

  await categories.seedDefaultCategories();
  await fxLookup.seedDefaultExchangeRates(baseCurrency: currency);
  await accounts.seedStarterAccountIfEmpty(defaultCurrency: currency);
}
