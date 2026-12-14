import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/ocr_grouping.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';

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

  test('merchant rules seeding, custom rule priority, and deletion', () async {
    final rulesSvc = container.read(merchantRulesServiceProvider);
    final seeded = await rulesSvc.listMerchantRules();
    expect(seeded.length, 33);

    final cats =
        await container.read(categoriesServiceProvider).listCategories(
              categoryType: CategoryType.expense,
            );
    final dining = cats.firstWhere((c) => c.name == '餐飲');

    // Duplicate keyword throws ConflictError
    await expectLater(
      rulesSvc.createMerchantRule(keyword: 'WELLCOME', categoryId: dining.id),
      throwsA(isA<ConflictError>()),
    );

    // Custom high-priority rule overrides suggestion
    final custom = await rulesSvc.createMerchantRule(
      keyword: '壽司郎',
      categoryId: dining.id,
      priority: 250,
    );
    final suggested = await rulesSvc.suggestCategoryForReceipt(
      merchant: '壽司郎香港',
      text: '壽司郎\n三文魚 27.00',
    );
    expect(suggested.$1, dining.id);
    expect(suggested.$2, '餐飲');
    expect(suggested.$3, '壽司郎');

    await rulesSvc.deleteMerchantRule(custom.id);
    final afterDelete = await rulesSvc.listMerchantRules();
    expect(afterDelete.length, 33);
  });

  test(
      'scanReceiptBoxes groups OCR boxes, masks PII, detects duplicate fingerprints on confirm',
      () async {
    final receiptsSvc = container.read(receiptsServiceProvider);
    final accounts =
        await container.read(accountsServiceProvider).listAccounts();

    final boxes = [
      const OcrBox(
        text: 'WELLCOME',
        xLeft: 40,
        xRight: 180,
        yCenter: 30,
        height: 20,
        score: 0.99,
      ),
      const OcrBox(
        text: '2026-12-08',
        xLeft: 40,
        xRight: 160,
        yCenter: 60,
        height: 18,
        score: 0.98,
      ),
      const OcrBox(
        text: '維他檸檬茶',
        xLeft: 40,
        xRight: 180,
        yCenter: 95,
        height: 18,
        score: 0.96,
      ),
      const OcrBox(
        text: '25.00',
        xLeft: 320,
        xRight: 400,
        yCenter: 96,
        height: 18,
        score: 0.97,
      ),
      const OcrBox(
        text: 'TOTAL',
        xLeft: 40,
        xRight: 120,
        yCenter: 150,
        height: 20,
        score: 0.99,
      ),
      const OcrBox(
        text: '25.00',
        xLeft: 320,
        xRight: 400,
        yCenter: 151,
        height: 20,
        score: 0.99,
      ),
      const OcrBox(
        text: '八達通 12345678(9)',
        xLeft: 40,
        xRight: 240,
        yCenter: 185,
        height: 18,
        score: 0.95,
      ),
    ];

    final preview = await receiptsSvc.scanReceiptBoxes(boxes, currency: 'HKD');
    expect(preview.merchant, '惠康 Wellcome');
    expect(preview.suggestedCategoryName, '日用');
    expect(formatMoneyString(preview.totalAmount!), '25.00');
    expect(preview.maskedText.contains('12345678(9)'), isFalse);
    expect(preview.maskedText.contains('****'), isTrue);
    expect(preview.duplicateMatch, isNull);
    expect(preview.fingerprint, isNotNull);

    final created = await receiptsSvc.confirmReceiptExpense(
      accountId: accounts.first.id,
      categoryId: preview.suggestedCategoryId!,
      amount: preview.totalAmount ?? Decimal.parse('25.00'),
      occurredOn: preview.occurredOn,
      note: preview.suggestedNote,
      receiptFingerprint: preview.fingerprint,
    );
    expect(created.receiptFingerprint, preview.fingerprint);

    // Second scan of identical receipt flags duplicateMatch
    final duplicateScan =
        await receiptsSvc.scanReceiptBoxes(boxes, currency: 'HKD');
    expect(duplicateScan.duplicateMatch, isNotNull);
    expect(duplicateScan.duplicateMatch!.transactionId, created.id);
  });

  test('foreign JPY/EUR receipt scan resolves HKD FX preview and converts on confirm', () async {
    final receiptsSvc = container.read(receiptsServiceProvider);
    final accounts =
        await container.read(accountsServiceProvider).listAccounts();
    final cats = await container.read(categoriesServiceProvider).listCategories(
          categoryType: CategoryType.expense,
        );

    final jpyPreview = await receiptsSvc.scanReceiptText(
      [
        'JR SHIKOKU',
        '2010.-3.11',
        '金额 ￥ 210（消费税等）',
      ],
      currency: 'HKD',
      baseCurrency: 'HKD',
    );
    expect(jpyPreview.currency, 'JPY');
    expect(formatMoneyString(jpyPreview.totalAmount!), '210.00');
    expect(jpyPreview.fxRate, Decimal.parse('0.052'));
    expect(formatMoneyString(jpyPreview.convertedBaseAmount!), '10.92');

    final hkdAcc = accounts.firstWhere((a) => a.currency == 'HKD');
    final convertedTx = await receiptsSvc.confirmReceiptExpense(
      accountId: hkdAcc.id,
      categoryId: cats.first.id,
      amount: jpyPreview.totalAmount!,
      occurredOn: jpyPreview.occurredOn,
      note: 'JR 四國車票',
      receiptFingerprint: jpyPreview.fingerprint,
      receiptCurrency: 'JPY',
      convertToAccountCurrency: true,
    );
    expect(convertedTx.currency, 'HKD');
    expect(formatMoneyString(convertedTx.amount), '10.92');
    expect(convertedTx.note, contains('JPY 210.00'));

    final unConvertedTx = await receiptsSvc.confirmReceiptExpense(
      accountId: hkdAcc.id,
      categoryId: cats.first.id,
      amount: Decimal.parse('15.00'),
      occurredOn: DateTime(2026, 5, 11),
      note: '手動調整港幣',
      receiptCurrency: 'EUR',
      convertToAccountCurrency: false,
    );
    expect(formatMoneyString(unConvertedTx.amount), '15.00');
    expect(unConvertedTx.note, '手動調整港幣');
  });
}
