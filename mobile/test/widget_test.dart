import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/data/fx_api/fx_fetchers.dart';
import 'package:pocketledger_mobile/main.dart';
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

void main() {
  testWidgets(
      'Overview renders, top refresh icon is removed, and FX calculator works',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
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
    // Still no redundant refresh icon on FX calculator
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
}
