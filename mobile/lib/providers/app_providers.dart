import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../data/fx_api/fx_fetchers.dart';
import '../domain/enums.dart';
import '../domain/overview.dart';
import '../platform/ocr/offline_ocr_channel.dart';
import '../services/accounts_service.dart';
import '../services/categories_service.dart';
import '../services/fx_service.dart';
import '../services/merchant_rules_service.dart';
import '../services/overview_service.dart';
import '../services/quick_entry_service.dart';
import '../services/receipts_service.dart';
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

final fxServiceProvider = Provider<FxService>((ref) {
  return FxService(ref.watch(databaseProvider));
});

final fxFetcherProvider = Provider<FxRateFetcher>((ref) {
  return createDefaultFxFetcher();
});

final accountsServiceProvider = Provider<AccountsService>((ref) {
  return AccountsService(
    ref.watch(databaseProvider),
    ref.watch(fxServiceProvider),
  );
});

final transactionsServiceProvider = Provider<TransactionsService>((ref) {
  return TransactionsService(
    ref.watch(databaseProvider),
    ref.watch(fxServiceProvider),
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

final merchantRulesServiceProvider = Provider<MerchantRulesService>((ref) {
  return MerchantRulesService(ref.watch(databaseProvider));
});

final receiptsServiceProvider = Provider<ReceiptsService>((ref) {
  return ReceiptsService(
    ref.watch(databaseProvider),
    ref.watch(merchantRulesServiceProvider),
    ref.watch(transactionsServiceProvider),
  );
});

final offlineOcrScannerProvider = Provider<OfflineOcrScanner>((ref) {
  return const MethodChannelOfflineOcrScanner();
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

final fxLastStatusProvider =
    StateProvider<FxAutoRefreshResult?>((ref) => null);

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

final fxMetaProvider = FutureProvider<FxRateMeta>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final baseCurrency = ref.watch(defaultCurrencyProvider);
  final service = ref.watch(fxServiceProvider);
  return service.getLatestFxMeta(toCurrency: baseCurrency);
});

final fxRatesListProvider = FutureProvider<List<ExchangeRateView>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final baseCurrency = ref.watch(defaultCurrencyProvider);
  final service = ref.watch(fxServiceProvider);
  return service.listLatestExchangeRates(toCurrency: baseCurrency);
});

final merchantRulesProvider =
    FutureProvider<List<MerchantRuleView>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final service = ref.watch(merchantRulesServiceProvider);
  return service.listMerchantRules();
});

/// Refresh FX rates if stale (or when [force] is true), safely falling back offline.
Future<FxAutoRefreshResult> triggerFxRefresh(
  WidgetRef ref, {
  bool force = false,
}) async {
  final baseCurrency = ref.read(defaultCurrencyProvider);
  final fxService = ref.read(fxServiceProvider);
  final fetcher = ref.read(fxFetcherProvider);

  final result = await fxService.autoRefreshExchangeRatesIfStale(
    baseCurrency: baseCurrency,
    fetcher: fetcher,
    force: force,
  );
  ref.read(fxLastStatusProvider.notifier).state = result;
  if (result.changed) {
    bumpLedgerRevision(ref);
  }
  return result;
}

/// Run idempotent startup seeding and hydrate persisted settings into Riverpod.
Future<void> bootstrapPocketLedger(ProviderContainer container) async {
  final settings = container.read(settingsServiceProvider);
  final categories = container.read(categoriesServiceProvider);
  final merchantRules = container.read(merchantRulesServiceProvider);
  final fxService = container.read(fxServiceProvider);
  final accounts = container.read(accountsServiceProvider);

  final currency = await settings.getDefaultCurrency();
  final themeMode = await settings.getThemeMode();
  container.read(defaultCurrencyProvider.notifier).state = currency;
  container.read(themeModeProvider.notifier).state = themeMode;

  await categories.seedDefaultCategories();
  await merchantRules.seedDefaultMerchantRules();
  await fxService.seedDefaultExchangeRates(baseCurrency: currency);
  await accounts.seedStarterAccountIfEmpty(defaultCurrency: currency);
}
