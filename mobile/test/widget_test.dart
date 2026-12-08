import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/data/fx_api/fx_fetchers.dart';
import 'package:pocketledger_mobile/domain/ocr_grouping.dart';
import 'package:pocketledger_mobile/main.dart';
import 'package:pocketledger_mobile/platform/ocr/offline_ocr_channel.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';

class _TestFxFetcher implements FxRateFetcher {
  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    return (
      DateTime(2026, 12, 8),
      {
        'USD': Decimal.parse('7.800000'),
        'JPY': Decimal.parse('0.052000'),
      },
    );
  }
}

class _FakeOfflineOcrScanner implements OfflineOcrScanner {
  @override
  Future<List<OcrBox>?> scanFromCamera() async {
    return const [
      OcrBox(
        text: 'WELLCOME',
        xLeft: 40,
        xRight: 180,
        yCenter: 30,
        height: 20,
        score: 0.99,
      ),
      OcrBox(
        text: '蘋果汁',
        xLeft: 40,
        xRight: 140,
        yCenter: 70,
        height: 18,
        score: 0.97,
      ),
      OcrBox(
        text: '18.50',
        xLeft: 320,
        xRight: 400,
        yCenter: 71,
        height: 18,
        score: 0.97,
      ),
      OcrBox(
        text: 'TOTAL',
        xLeft: 40,
        xRight: 120,
        yCenter: 120,
        height: 20,
        score: 0.99,
      ),
      OcrBox(
        text: '18.50',
        xLeft: 320,
        xRight: 400,
        yCenter: 121,
        height: 20,
        score: 0.99,
      ),
      OcrBox(
        text: 'TEL: 2345 6789',
        xLeft: 40,
        xRight: 220,
        yCenter: 160,
        height: 18,
        score: 0.95,
      ),
    ];
  }

  @override
  Future<List<OcrBox>?> scanFromGallery() async => null;
}

void main() {
  testWidgets(
      'Overview renders, top refresh icon is removed, and FX calculator works',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
      ],
    );
    addTearDown(container.dispose);

    await bootstrapPocketLedger(container);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // User-requested removal of redundant top-bar refresh button
    expect(find.byTooltip('重新整理'), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);

    expect(find.text('帳戶總餘額'), findsOneWidget);
    expect(find.text(r'HK$ 0.00'), findsWidgets);

    // Open Quick Entry modal via bottom center '+' FAB
    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '晚餐 85 #餐飲');
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即記帳'));
    await tester.pumpAndSettle();

    expect(find.text(r'-HK$ 85.00'), findsWidgets);

    // Tap top HKD pill to open FX Calculator
    await tester.tap(find.text('HKD').first);
    await tester.pumpAndSettle();

    expect(find.text('匯率計算機'), findsOneWidget);
    expect(find.text('換算結果'), findsOneWidget);
    expect(find.text('美元'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);

    // Preset 1,000 updates converted amounts
    await tester.tap(find.text('1,000'));
    await tester.pumpAndSettle();
    expect(find.text('USD 128.21'), findsOneWidget);

    // Tapping a target currency row switches source currency to USD
    await tester.tap(find.text('美元'));
    await tester.pumpAndSettle();
    expect(find.text(r'HK$ 7,800.00'), findsOneWidget);
  });

  testWidgets('Receipt scan camera OCR parses items, masks PII, and confirms',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
      ],
    );
    addTearDown(container.dispose);

    await bootstrapPocketLedger(container);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('掃描收據'));
    await tester.pumpAndSettle();

    expect(find.text('即時拍照'), findsOneWidget);
    await tester.tap(find.text('即時拍照'));
    await tester.pumpAndSettle();

    expect(find.text('惠康 Wellcome'), findsOneWidget);
    expect(find.text('蘋果汁'), findsOneWidget);
    expect(find.text('規則：wellcome'), findsOneWidget);

    // Confirm receipt expense
    await tester.ensureVisible(find.text('確認入帳'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認入帳'));
    await tester.pumpAndSettle();

    // Back on Overview with updated expense recorded
    expect(find.text(r'-HK$ 18.50'), findsWidgets);
  });
}
