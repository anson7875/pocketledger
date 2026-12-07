import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/main.dart';

void main() {
  testWidgets('PocketLedger M0 bootstrap screen renders and toggles theme', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: PocketLedgerApp()));

    expect(find.text('PocketLedger'), findsOneWidget);
    expect(find.text('PocketLedger Mobile · M0 就緒'), findsOneWidget);
    expect(find.text(r'HK$ 1,234.56'), findsOneWidget);

    final materialAppBefore = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(materialAppBefore.themeMode, ThemeMode.system);

    await tester.tap(find.byTooltip('切換深淺色主題'));
    await tester.pumpAndSettle();

    final materialAppAfter = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(materialAppAfter.themeMode, isNot(ThemeMode.system));
  });
}
