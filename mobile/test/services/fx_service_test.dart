import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/data/fx_api/fx_fetchers.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/fx.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';

class _FakeFxFetcher implements FxRateFetcher {
  _FakeFxFetcher({this.rates, this.shouldFail = false});

  final Map<String, Decimal>? rates;
  final bool shouldFail;
  int calls = 0;

  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    calls++;
    if (shouldFail) {
      throw const ValidationError('offline');
    }
    final now = DateTime.now();
    return (
      DateTime(now.year, now.month, now.day),
      rates ?? {'USD': Decimal.parse('7.800000')},
    );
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

  test('upsertExchangeRate creates, updates same date, and validates inputs',
      () async {
    final fxSvc = container.read(fxServiceProvider);
    final day = DateTime(2026, 12, 8);

    final created = await fxSvc.upsertExchangeRate(
      fromCurrency: 'USD',
      toCurrency: 'HKD',
      rate: '7.790000',
      asOfDate: day,
      source: 'manual',
    );
    expect(formatRateString(created.rate), '7.790000');
    expect(created.source, 'manual');

    final updated = await fxSvc.upsertExchangeRate(
      fromCurrency: 'USD',
      toCurrency: 'HKD',
      rate: '7.810000',
      asOfDate: day,
      source: 'manual',
    );
    expect(updated.id, created.id);
    expect(formatRateString(updated.rate), '7.810000');

    await expectLater(
      fxSvc.upsertExchangeRate(
        fromCurrency: 'HKD',
        toCurrency: 'HKD',
        rate: '1.1',
      ),
      throwsA(isA<ValidationError>()),
    );
  });

  test('convertToAllCurrencies converts exact Decimal amounts across all pairs',
      () async {
    final fxSvc = container.read(fxServiceProvider);
    final items = await fxSvc.convertToAllCurrencies(
      amount: Decimal.parse('100.00'),
      fromCurrency: 'HKD',
      baseCurrency: 'HKD',
    );
    expect(items.length, supportedCurrencies.length - 1);
    final usd = items.firstWhere((item) => item.currency == 'USD');
    // 100 / 7.78 = 12.853470 -> 100 * 0.128535 = 12.85
    expect(formatRateString(usd.rate), '0.128535');
    expect(formatMoneyString(usd.convertedAmount), '12.85');
  });

  test('autoRefreshExchangeRatesIfStale handles updated, fresh, force, offline',
      () async {
    final fxSvc = container.read(fxServiceProvider);
    final fakeFetcher = _FakeFxFetcher(
      rates: {
        'USD': Decimal.parse('7.800000'),
        'JPY': Decimal.parse('0.053000'),
      },
    );

    final first = await fxSvc.autoRefreshExchangeRatesIfStale(
      baseCurrency: 'HKD',
      fetcher: fakeFetcher,
    );
    expect(first.refreshed, isTrue);
    expect(first.changed, isTrue);
    expect(first.status, 'updated');
    expect(fakeFetcher.calls, 1);

    // Within 5-minute cooldown -> returns fresh without hitting fetcher
    final second = await fxSvc.autoRefreshExchangeRatesIfStale(
      baseCurrency: 'HKD',
      fetcher: fakeFetcher,
    );
    expect(second.refreshed, isFalse);
    expect(second.status, 'fresh');
    expect(fakeFetcher.calls, 1);

    // Forced refresh hits fetcher again
    final forced = await fxSvc.autoRefreshExchangeRatesIfStale(
      baseCurrency: 'HKD',
      fetcher: fakeFetcher,
      force: true,
    );
    expect(forced.refreshed, isTrue);
    expect(forced.changed, isFalse);
    expect(fakeFetcher.calls, 2);

    // Offline fallback returns cached rates safely
    final offlineFetcher = _FakeFxFetcher(shouldFail: true);
    final offline = await fxSvc.autoRefreshExchangeRatesIfStale(
      baseCurrency: 'HKD',
      fetcher: offlineFetcher,
      force: true,
    );
    expect(offline.refreshed, isFalse);
    expect(offline.status, 'offline_fallback');
    expect(offline.message, '離線快取匯率');
  });

  test(
      'foreign currency transactions and cross-currency transfers freeze FX snapshot',
      () async {
    final accountsSvc = container.read(accountsServiceProvider);
    final txSvc = container.read(transactionsServiceProvider);
    final categories =
        await container.read(categoriesServiceProvider).listCategories(
              categoryType: CategoryType.expense,
            );

    final hkdAcc = (await accountsSvc.listAccounts()).first;
    final usdAcc = await accountsSvc.createAccount(
      name: '美元帳戶',
      accountType: AccountType.bank,
      currency: 'USD',
      initialBalance: Decimal.parse('200.00'),
    );

    // Spend 10.00 USD -> frozen fx_rate 7.780000, base_amount 77.80 HKD
    final tx = await txSvc.createTransaction(
      transactionType: TransactionType.expense,
      accountId: usdAcc.id,
      categoryId: categories.first.id,
      amount: Decimal.parse('10.00'),
      baseCurrency: 'HKD',
      occurredOn: DateTime(2026, 12, 8),
    );
    expect(tx.currency, 'USD');
    expect(formatRateString(tx.fxRate), '7.780000');
    expect(formatMoneyString(tx.baseAmount), '77.80');

    // Transfer 50.00 USD -> HKD account: 50 * 7.78 = 389.00 HKD
    final transfer = await txSvc.createTransaction(
      transactionType: TransactionType.transfer,
      accountId: usdAcc.id,
      toAccountId: hkdAcc.id,
      amount: Decimal.parse('50.00'),
      baseCurrency: 'HKD',
      occurredOn: DateTime(2026, 12, 8),
    );
    expect(formatMoneyString(transfer.toAmount!), '389.00');

    final updatedUsd = await accountsSvc.getAccount(usdAcc.id);
    final updatedHkd = await accountsSvc.getAccount(hkdAcc.id);
    expect(formatMoneyString(updatedUsd.balance), '140.00');
    expect(formatMoneyString(updatedHkd.balance), '389.00');
  });
}
