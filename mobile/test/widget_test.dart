import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/main.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';

void main() {
  testWidgets('Overview renders seeded starter balance and records quick entry',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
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

    expect(find.text('帳戶總餘額'), findsOneWidget);
    expect(find.text(r'HK$ 0.00'), findsWidgets);

    // Open Quick Entry modal via bottom center '+' FAB
    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();

    expect(find.text('單行快捷記帳'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '晚餐 85 #餐飲');
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即記帳'));
    await tester.pumpAndSettle();

    expect(find.text(r'-HK$ 85.00'), findsWidgets);
    expect(find.text('餐飲'), findsWidgets);
  });
}
