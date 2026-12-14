import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../data/fx_api/fx_fetchers.dart';
import '../data/share_api/share_api_client.dart';
import '../domain/analytics.dart';
import '../domain/app_security.dart';
import '../domain/enums.dart';
import '../domain/overview.dart';
import '../platform/app_security_channel.dart';
import '../platform/local_platform_actions.dart';
import '../platform/ocr/offline_ocr_channel.dart';
import '../services/accounts_service.dart';
import '../services/analytics_service.dart';
import '../services/backup_service.dart';
import '../services/budget_service.dart';
import '../services/categories_service.dart';
import '../services/demo_service.dart';
import '../services/fx_service.dart';
import '../services/groups_service.dart';
import '../services/merchant_rules_service.dart';
import '../services/overview_service.dart';
import '../services/quick_entry_service.dart';
import '../services/receipts_service.dart';
import '../services/recurring_service.dart';
import '../services/settings_service.dart';
import '../services/settlements_service.dart';
import '../services/share_sync_service.dart';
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

final budgetServiceProvider = Provider<BudgetService>((ref) {
  return BudgetService(ref.watch(databaseProvider));
});

final overviewServiceProvider = Provider<OverviewService>((ref) {
  return OverviewService(
    ref.watch(accountsServiceProvider),
    ref.watch(transactionsServiceProvider),
    ref.watch(budgetServiceProvider),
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
    ref.watch(fxServiceProvider),
  );
});

final groupsServiceProvider = Provider<GroupsService>((ref) {
  return GroupsService(
    ref.watch(databaseProvider),
    ref.watch(fxServiceProvider),
  );
});

final settlementsServiceProvider = Provider<SettlementsService>((ref) {
  return SettlementsService(
    ref.watch(databaseProvider),
    ref.watch(groupsServiceProvider),
  );
});

final recurringServiceProvider = Provider<RecurringService>((ref) {
  return RecurringService(
    ref.watch(databaseProvider),
    ref.watch(fxServiceProvider),
  );
});

final analyticsServiceProvider = Provider<AnalyticsService>((ref) {
  return AnalyticsService(
    ref.watch(databaseProvider),
    ref.watch(fxServiceProvider),
  );
});

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref.watch(databaseProvider));
});

final enableDemoDataProvider = Provider<bool>((ref) => !kReleaseMode);

final demoServiceProvider = Provider<DemoService>((ref) {
  return DemoService(
    ref.watch(databaseProvider),
    ref.watch(categoriesServiceProvider),
    ref.watch(merchantRulesServiceProvider),
    ref.watch(fxServiceProvider),
    ref.watch(accountsServiceProvider),
    ref.watch(transactionsServiceProvider),
    ref.watch(groupsServiceProvider),
    ref.watch(settlementsServiceProvider),
    ref.watch(recurringServiceProvider),
    ref.watch(budgetServiceProvider),
  );
});

final offlineOcrScannerProvider = Provider<OfflineOcrScanner>((ref) {
  return const MethodChannelOfflineOcrScanner();
});

final localPlatformActionsProvider = Provider<LocalPlatformActions>((ref) {
  return MethodChannelLocalPlatformActions();
});

final localAppSecurityProvider = Provider<LocalAppSecurity>((ref) {
  return MethodChannelLocalAppSecurity();
});

final appClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final shareApiClientProvider = Provider<ShareApiClient>((ref) {
  return const HttpShareApiClient();
});

final shareSyncServiceProvider = Provider<ShareSyncService>((ref) {
  return ShareSyncService(
    ref.watch(databaseProvider),
    ref.watch(shareApiClientProvider),
    ref.watch(groupsServiceProvider),
    ref.watch(settlementsServiceProvider),
    ref.watch(fxServiceProvider),
  );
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

final privacyHideAmountsProvider = StateProvider<bool>((ref) => false);

final privacyHideOnLaunchProvider = StateProvider<bool>((ref) => false);

final appLockEnabledProvider = StateProvider<bool>((ref) => false);

final appLockTimeoutProvider =
    StateProvider<AppLockTimeout>((ref) => AppLockTimeout.immediate);

final backgroundPrivacyShieldProvider = StateProvider<bool>((ref) => false);

final screenshotProtectionProvider = StateProvider<bool>((ref) => false);

final appLockedProvider = StateProvider<bool>((ref) => false);

final appSecurityAuthInProgressProvider = StateProvider<bool>((ref) => false);

abstract final class AppTabs {
  static const int overview = 0;
  static const int transactions = 1;
  static const int analytics = 2;
  static const int receipt = 3;
  static const int groups = 4;
  static const int accounts = 5;
}

final activeTabProvider = StateProvider<int>((ref) => AppTabs.overview);

final showArchivedAccountsProvider = StateProvider<bool>((ref) => false);

final showArchivedCategoriesProvider = StateProvider<bool>((ref) => false);

final analyticsMonthsProvider = StateProvider<int>((ref) => 6);

final selectedAnnualYearProvider =
    StateProvider<int>((ref) => DateTime.now().year);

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

final groupsProvider = FutureProvider<List<SplitGroupSummary>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(groupsServiceProvider).listGroups();
});

final allGroupShareLinksProvider =
    FutureProvider<Map<int, GroupShareLinkView>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(shareSyncServiceProvider).listAllGroupShareLinks();
});

final groupShareLinkProvider =
    FutureProvider.family<GroupShareLinkView?, int>((ref, groupId) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(shareSyncServiceProvider).getGroupShareLink(groupId);
});

final subscribedGroupsProvider =
    FutureProvider<List<SubscribedSharedGroupSummary>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(shareSyncServiceProvider).listSubscriptions();
});

final subscribedGroupDetailProvider =
    FutureProvider.family<SubscribedSharedGroupDetail, int>((ref, id) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(shareSyncServiceProvider).getSubscription(id);
});

final shareServerBaseUrlProvider = FutureProvider<String>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(shareSyncServiceProvider).getShareServerBaseUrl();
});

/// Bump revision and asynchronously sync host cloud share if enabled on [groupId].
Future<void> notifyGroupMutated(WidgetRef ref, int groupId) async {
  bumpLedgerRevision(ref);
  try {
    await ref.read(shareSyncServiceProvider).markGroupSharePendingAndSync(groupId);
    bumpLedgerRevision(ref);
  } on Object {
    // Keep offline pending state without interrupting local edits.
  }
}

final groupDetailProvider =
    FutureProvider.family<SplitGroupDetail, int>((ref, groupId) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(groupsServiceProvider).getGroup(groupId);
});

final groupSettlementsProvider =
    FutureProvider.family<GroupSettlementOverview, int>((ref, groupId) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(settlementsServiceProvider).getGroupSettlements(groupId);
});

final recurringRulesProvider =
    FutureProvider<List<RecurringRuleView>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(recurringServiceProvider).listRecurringRules();
});

final monthlyBudgetProvider = FutureProvider<Decimal?>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(budgetServiceProvider).getMonthlyBudget();
});

final analyticsOverviewProvider =
    FutureProvider<AnalyticsOverview>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final months = ref.watch(analyticsMonthsProvider);
  final baseCurrency = ref.watch(defaultCurrencyProvider);
  return ref.watch(analyticsServiceProvider).getAnalyticsOverview(
        months: months,
        baseCurrency: baseCurrency,
      );
});

final annualSummaryProvider = FutureProvider<AnnualSummary>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final year = ref.watch(selectedAnnualYearProvider);
  final baseCurrency = ref.watch(defaultCurrencyProvider);
  return ref.watch(analyticsServiceProvider).getAnnualSummary(
        year: year,
        baseCurrency: baseCurrency,
      );
});

/// Refresh FX rates if stale and materialize any due recurring rules.
Future<FxAutoRefreshResult> triggerFxRefresh(
  WidgetRef ref, {
  bool force = false,
}) async {
  final baseCurrency = ref.read(defaultCurrencyProvider);
  final fxService = ref.read(fxServiceProvider);
  final fetcher = ref.read(fxFetcherProvider);

  final recurringCreated = await ref
      .read(recurringServiceProvider)
      .processDueRecurringRules(baseCurrency: baseCurrency);

  var cloudChanged = 0;
  try {
    final shareSync = ref.read(shareSyncServiceProvider);
    cloudChanged += await shareSync.syncAllPendingHostShares();
    cloudChanged += await shareSync.refreshAllSubscriptions();
  } on Object {
    // Offline or unreachable share server should not block pull-to-refresh.
  }

  final result = await fxService.autoRefreshExchangeRatesIfStale(
    baseCurrency: baseCurrency,
    fetcher: fetcher,
    force: force,
  );
  ref.read(fxLastStatusProvider.notifier).state = result;
  if (result.changed || recurringCreated > 0 || cloudChanged > 0) {
    bumpLedgerRevision(ref);
  }
  return result;
}

/// Run idempotent startup seeding, due recurring rules, and hydrate persisted settings.
Future<void> bootstrapPocketLedger(ProviderContainer container) async {
  final settings = container.read(settingsServiceProvider);
  final categories = container.read(categoriesServiceProvider);
  final merchantRules = container.read(merchantRulesServiceProvider);
  final fxService = container.read(fxServiceProvider);
  final accounts = container.read(accountsServiceProvider);
  final recurring = container.read(recurringServiceProvider);

  final currency = await settings.getDefaultCurrency();
  final themeMode = await settings.getThemeMode();
  final hideOnLaunch = await settings.getPrivacyHideOnLaunch();
  final savedHideAmounts = await settings.getPrivacyHideAmounts();
  final appLockEnabled = await settings.getAppLockEnabled();
  final appLockTimeout = await settings.getAppLockTimeout();
  final backgroundShield = await settings.getBackgroundPrivacyShield();
  final screenshotProtection = await settings.getScreenshotProtection();
  container.read(defaultCurrencyProvider.notifier).state = currency;
  container.read(themeModeProvider.notifier).state = themeMode;
  container.read(privacyHideOnLaunchProvider.notifier).state = hideOnLaunch;
  container.read(privacyHideAmountsProvider.notifier).state =
      hideOnLaunch ? true : savedHideAmounts;
  container.read(appLockEnabledProvider.notifier).state = appLockEnabled;
  container.read(appLockTimeoutProvider.notifier).state = appLockTimeout;
  container.read(backgroundPrivacyShieldProvider.notifier).state =
      backgroundShield;
  container.read(screenshotProtectionProvider.notifier).state =
      screenshotProtection;
  container.read(appLockedProvider.notifier).state = appLockEnabled;
  if (screenshotProtection) {
    await container
        .read(localAppSecurityProvider)
        .setFlagSecure(screenshotProtection);
  }

  await categories.seedDefaultCategories();
  await merchantRules.seedDefaultMerchantRules();
  await fxService.seedDefaultExchangeRates(baseCurrency: currency);
  await accounts.seedStarterAccountIfEmpty(defaultCurrency: currency);
  await recurring.processDueRecurringRules(baseCurrency: currency);

  try {
    await container.read(shareSyncServiceProvider).syncAllPendingHostShares();
  } on Object {
    // Keep offline pending state on startup.
  }
}
