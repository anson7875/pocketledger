import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/domain/app_security.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/platform/app_security_channel.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';

class _TestLocalAppSecurity implements LocalAppSecurity {
  bool? lastFlagSecure;

  @override
  Future<bool> canAuthenticate() async => true;

  @override
  Future<BiometricAuthOutcome> authenticate({required String reason}) async =>
      BiometricAuthOutcome.authenticated;

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    lastFlagSecure = enabled;
    return true;
  }
}

void main() {
  late ProviderContainer container;
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
      ],
    );
    await bootstrapPocketLedger(container);
  });

  tearDown(() async {
    container.dispose();
  });

  test('startup seeding populates categories, rates, and starter account',
      () async {
    final categories =
        await container.read(categoriesServiceProvider).listCategories();
    expect(categories.length, 13);

    final accounts =
        await container.read(accountsServiceProvider).listAccounts();
    expect(accounts.length, 1);
    expect(accounts.first.name, '現金');
    expect(accounts.first.isDefault, isTrue);
    expect(formatMoneyString(accounts.first.balance), '0.00');
  });

  test('account CRUD, archive promotion, and in-use delete protection',
      () async {
    final accountsSvc = container.read(accountsServiceProvider);
    final txSvc = container.read(transactionsServiceProvider);
    final categories =
        await container.read(categoriesServiceProvider).listCategories(
              categoryType: CategoryType.expense,
            );

    final bank = await accountsSvc.createAccount(
      name: '銀行',
      accountType: AccountType.bank,
      initialBalance: Decimal.parse('1000.00'),
      isDefault: true,
    );
    expect(bank.isDefault, isTrue);

    await txSvc.createTransaction(
      transactionType: TransactionType.expense,
      accountId: bank.id,
      categoryId: categories.first.id,
      amount: Decimal.parse('150.25'),
      note: '晚餐',
    );

    final updatedBank = await accountsSvc.getAccount(bank.id);
    expect(formatMoneyString(updatedBank.balance), '849.75');

    await expectLater(
      accountsSvc.deleteAccount(bank.id),
      throwsA(isA<ResourceInUseError>()),
    );

    final archivedBank = await accountsSvc.archiveAccount(bank.id);
    expect(archivedBank.isArchived, isTrue);
    expect(archivedBank.isDefault, isFalse);

    final activeList = await accountsSvc.listAccounts();
    expect(activeList.length, 1);
    expect(activeList.first.name, '現金');
    expect(activeList.first.isDefault, isTrue);
  });

  test('category CRUD and in-use delete protection', () async {
    final catSvc = container.read(categoriesServiceProvider);
    final txSvc = container.read(transactionsServiceProvider);
    final accounts =
        await container.read(accountsServiceProvider).listAccounts();

    final custom = await catSvc.createCategory(
      name: '寵物',
      categoryType: CategoryType.expense,
    );
    expect(custom.name, '寵物');

    final renamed = await catSvc.updateCategory(custom.id, name: '毛孩');
    expect(renamed.name, '毛孩');

    await txSvc.createTransaction(
      transactionType: TransactionType.expense,
      accountId: accounts.first.id,
      categoryId: renamed.id,
      amount: Decimal.parse('88.00'),
    );

    await expectLater(
      catSvc.deleteCategory(renamed.id),
      throwsA(isA<ResourceInUseError>()),
    );

    final archived = await catSvc.archiveCategory(renamed.id);
    expect(archived.isArchived, isTrue);
  });

  test(
      'quick entry auto-creates unknown category, transfers update balances, and overview excludes transfers',
      () async {
    final accountsSvc = container.read(accountsServiceProvider);
    final txSvc = container.read(transactionsServiceProvider);
    final quickSvc = container.read(quickEntryServiceProvider);
    final overviewSvc = container.read(overviewServiceProvider);

    final wallet = await accountsSvc.createAccount(
      name: '八達通',
      accountType: AccountType.eWallet,
      initialBalance: Decimal.parse('500.00'),
    );

    final preview = await quickSvc.previewQuickEntry('咖啡 45.5 #咖啡廳');
    expect(preview.categoryWillBeCreated, isTrue);
    expect(preview.categoryName, '咖啡廳');
    expect(preview.accountName, '現金');

    final createdExpense = await quickSvc.createQuickEntry(
      '咖啡 45.5 #咖啡廳',
      occurredOn: DateTime(2026, 12, 5),
    );
    expect(createdExpense.categoryName, '咖啡廳');
    expect(formatMoneyString(createdExpense.amount), '45.50');

    final salaryCat = (await container
            .read(categoriesServiceProvider)
            .listCategories(categoryType: CategoryType.income))
        .first;
    await txSvc.createTransaction(
      transactionType: TransactionType.income,
      accountId: wallet.id,
      categoryId: salaryCat.id,
      amount: Decimal.parse('2000.00'),
      occurredOn: DateTime(2026, 12, 1),
    );

    final cash = (await accountsSvc.listAccounts())
        .firstWhere((a) => a.name == '現金');

    // Transfer 300 from 八達通 -> 現金
    await txSvc.createTransaction(
      transactionType: TransactionType.transfer,
      accountId: wallet.id,
      toAccountId: cash.id,
      amount: Decimal.parse('300.00'),
      occurredOn: DateTime(2026, 12, 6),
    );

    final cashAfter = await accountsSvc.getAccount(cash.id);
    final walletAfter = await accountsSvc.getAccount(wallet.id);
    // 現金: 0 - 45.50 + 300.00 = 254.50
    expect(formatMoneyString(cashAfter.balance), '254.50');
    // 八達通: 500 + 2000 - 300 = 2200.00
    expect(formatMoneyString(walletAfter.balance), '2200.00');

    final overview = await overviewSvc.getMonthlyOverview(
      month: '2026-12',
      currency: 'HKD',
    );
    expect(formatMoneyString(overview.totalAccountBalance), '2454.50');
    expect(formatMoneyString(overview.totalIncome), '2000.00');
    expect(formatMoneyString(overview.totalExpenses), '45.50');
    expect(formatMoneyString(overview.netCashFlow), '1954.50');
  });

  test('settings persist currency and theme mode', () async {
    final settings = container.read(settingsServiceProvider);
    await settings.setDefaultCurrency('twd');
    await settings.setThemeMode(ThemeMode.dark);

    expect(await settings.getDefaultCurrency(), 'TWD');
    expect(await settings.getThemeMode(), ThemeMode.dark);
  });

  test('settings persist privacy flags and bootstrap applies hide-on-launch',
      () async {
    final settings = container.read(settingsServiceProvider);
    expect(await settings.getPrivacyHideAmounts(), isFalse);
    expect(await settings.getPrivacyHideOnLaunch(), isFalse);

    await settings.setPrivacyHideAmounts(true);
    expect(await settings.getPrivacyHideAmounts(), isTrue);

    await settings.setPrivacyHideAmounts(false);
    await settings.setPrivacyHideOnLaunch(true);
    expect(await settings.getPrivacyHideAmounts(), isFalse);
    expect(await settings.getPrivacyHideOnLaunch(), isTrue);

    // Re-running bootstrap on the same DB must enforce hidden state when hideOnLaunch is on.
    await bootstrapPocketLedger(container);
    expect(container.read(privacyHideOnLaunchProvider), isTrue);
    expect(container.read(privacyHideAmountsProvider), isTrue);
  });

  test('settings persist app security preferences and bootstrap hydrates lock',
      () async {
    final fakeSecurity = _TestLocalAppSecurity();
    final secContainer = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localAppSecurityProvider.overrideWithValue(fakeSecurity),
      ],
    );
    addTearDown(secContainer.dispose);

    final settings = secContainer.read(settingsServiceProvider);
    expect(await settings.getAppLockEnabled(), isFalse);
    expect(await settings.getAppLockTimeout(), AppLockTimeout.immediate);
    expect(await settings.getBackgroundPrivacyShield(), isFalse);
    expect(await settings.getScreenshotProtection(), isFalse);

    await settings.setAppLockEnabled(true);
    await settings.setAppLockTimeout(AppLockTimeout.fiveMinutes);
    await settings.setBackgroundPrivacyShield(true);
    await settings.setScreenshotProtection(true);

    expect(await settings.getAppLockEnabled(), isTrue);
    expect(await settings.getAppLockTimeout(), AppLockTimeout.fiveMinutes);
    expect(await settings.getBackgroundPrivacyShield(), isTrue);
    expect(await settings.getScreenshotProtection(), isTrue);

    await bootstrapPocketLedger(secContainer);
    expect(secContainer.read(appLockEnabledProvider), isTrue);
    expect(secContainer.read(appLockedProvider), isTrue);
    expect(secContainer.read(appLockTimeoutProvider), AppLockTimeout.fiveMinutes);
    expect(secContainer.read(backgroundPrivacyShieldProvider), isTrue);
    expect(secContainer.read(screenshotProtectionProvider), isTrue);
    expect(fakeSecurity.lastFlagSecure, isTrue);
  });
}
