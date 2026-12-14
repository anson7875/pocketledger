import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/data/fx_api/fx_fetchers.dart';
import 'package:pocketledger_mobile/data/share_api/share_api_client.dart';
import 'package:pocketledger_mobile/domain/app_security.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/ocr_grouping.dart';
import 'package:pocketledger_mobile/main.dart';
import 'package:pocketledger_mobile/platform/app_security_channel.dart';
import 'package:pocketledger_mobile/platform/local_platform_actions.dart';
import 'package:pocketledger_mobile/platform/ocr/offline_ocr_channel.dart';
import 'package:pocketledger_mobile/providers/app_providers.dart';
import 'package:pocketledger_mobile/ui/features/analytics/analytics_screen.dart';
import 'package:pocketledger_mobile/ui/theme/bento_theme.dart';
import 'package:pocketledger_mobile/ui/widgets/bento_shared.dart';
import 'package:pocketledger_mobile/ui/widgets/qr_code_view.dart';

class _FakeLocalAppSecurity implements LocalAppSecurity {
  bool canAuth = true;
  final List<BiometricAuthOutcome> queuedOutcomes = [];
  int authCalls = 0;
  bool? lastFlagSecure;

  @override
  Future<bool> canAuthenticate() async => canAuth;

  @override
  Future<BiometricAuthOutcome> authenticate({required String reason}) async {
    authCalls += 1;
    if (queuedOutcomes.isNotEmpty) {
      return queuedOutcomes.removeAt(0);
    }
    return BiometricAuthOutcome.authenticated;
  }

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    lastFlagSecure = enabled;
    return true;
  }
}

class _FakeLocalPlatformActions implements LocalPlatformActions {
  String? contactToPick = '小明';
  String? lastSavedFilename;
  String? lastSavedContent;
  String? textToPick;
  String? lastSharedText;
  String? lastSharedSubject;
  String? qrToReturn;
  String? initialDeepLink;
  final StreamController<String> deepLinkController =
      StreamController<String>.broadcast();

  @override
  Future<String?> pickContactName() async => contactToPick;

  @override
  Future<bool> saveTextFile({
    required String filename,
    required String mimeType,
    required String content,
  }) async {
    lastSavedFilename = filename;
    lastSavedContent = content;
    return true;
  }

  @override
  Future<String?> pickTextFile({
    List<String> mimeTypes = const ['application/json', 'text/plain'],
  }) async =>
      textToPick;

  @override
  Future<void> shareText({required String text, String? subject}) async {
    lastSharedText = text;
    lastSharedSubject = subject;
  }

  @override
  Future<String?> scanQrCode() async => qrToReturn;

  @override
  Future<String?> getInitialDeepLink() async {
    final link = initialDeepLink;
    initialDeepLink = null;
    return link;
  }

  @override
  Stream<String> get deepLinkStream => deepLinkController.stream;
}

class _WidgetFakeShareApiClient implements ShareApiClient {
  final Map<String, ({String editToken, String ciphertext, String iv, int version})>
      _store = {};
  int _seq = 0;

  @override
  Future<bool> checkHealth(String serverBaseUrl) async => true;

  @override
  Future<RemoteShareCreated> createShare({
    required String serverBaseUrl,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
  }) async {
    _seq += 1;
    final id = 'widgetshare_$_seq';
    final tok = 'tok_$_seq';
    _store[id] = (
      editToken: tok,
      ciphertext: ciphertext,
      iv: iv,
      version: 1,
    );
    final now = DateTime.now().toUtc();
    return RemoteShareCreated(
      shareId: id,
      editToken: tok,
      version: 1,
      updatedAt: now,
      expiresAt:
          expiresInDays != null ? now.add(Duration(days: expiresInDays)) : null,
    );
  }

  @override
  Future<RemoteShareFetched> getShare({
    required String serverBaseUrl,
    required String shareId,
  }) async {
    final rec = _store[shareId];
    if (rec == null) {
      throw const NotFoundError('找不到分享。');
    }
    return RemoteShareFetched(
      shareId: shareId,
      ciphertext: rec.ciphertext,
      iv: rec.iv,
      version: rec.version,
      updatedAt: DateTime.now().toUtc(),
      expiresAt: null,
    );
  }

  @override
  Future<RemoteShareUpdated> updateShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
    bool updateExpiry = false,
  }) async {
    final rec = _store[shareId];
    if (rec == null) throw const NotFoundError('找不到分享。');
    if (rec.editToken != editToken) throw const ConflictError('無權修改。');
    final nextVer = rec.version + 1;
    _store[shareId] = (
      editToken: rec.editToken,
      ciphertext: ciphertext,
      iv: iv,
      version: nextVer,
    );
    return RemoteShareUpdated(
      shareId: shareId,
      version: nextVer,
      updatedAt: DateTime.now().toUtc(),
      expiresAt: null,
    );
  }

  @override
  Future<void> deleteShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
  }) async {
    _store.remove(shareId);
  }
}

class _TestFxFetcher implements FxRateFetcher {
  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    return (
      DateTime.now(),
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

    // Open Quick Entry modal via bottom center '+' FAB (Icon-First mode + +/- keypad)
    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.bySemanticsLabel('分類 餐飲'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('分類 餐飲'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('6'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('+'));
    await tester.tap(find.text('1'));
    await tester.tap(find.text('7'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('等於'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();

    expect(find.text(r'-HK$ 85.00'), findsWidgets);

    // Corner toggle opens legacy text shorthand mode
    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('文字快捷模式'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '午餐 25 #餐飲');
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即記帳'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text(r'-HK$ 25.00'), findsWidgets);

    // Tap top HKD pill to open FX Calculator
    await tester.tap(find.text('HKD').first);
    await tester.pumpAndSettle();

    expect(find.text('匯率計算機'), findsOneWidget);
    expect(find.text('換算結果'), findsOneWidget);
    expect(find.text('美元'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.textContaining('手動改率'), findsNothing);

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

    await tester.ensureVisible(find.text('掃描收據'));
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

  testWidgets(
      'Groups tab creates group with contact picker, adds split expense, and shares settlement',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final fakePlatform = _FakeLocalPlatformActions();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localPlatformActionsProvider.overrideWithValue(fakePlatform),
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

    // Switch to 分帳 tab
    await tester.tap(find.text('分帳'));
    await tester.pumpAndSettle();

    expect(find.text('建立第一個分帳群組'), findsOneWidget);
    await tester.tap(find.text('建立第一個分帳群組'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '群組名稱'),
      '大阪自由行',
    );
    await tester.tap(find.text('從聯絡人挑選'));
    await tester.pumpAndSettle();
    expect(find.text('小明'), findsWidgets);

    await tester.tap(find.text('建立群組'));
    await tester.pumpAndSettle();

    // Open group detail if list is shown
    if (find.text('新增分帳').evaluate().isEmpty) {
      await tester.tap(find.text('大阪自由行'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('新增分帳'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '消費說明'),
      '大阪燒晚餐',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.labelText?.startsWith('總金額') ?? false),
      ),
      '300',
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('儲存群組消費'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存群組消費'));
    await tester.pumpAndSettle();

    expect(find.text('大阪燒晚餐'), findsOneWidget);
    expect(find.textContaining('小明 → 我'), findsWidgets);

    await tester.ensureVisible(find.text('分享結算'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享結算'));
    await tester.pumpAndSettle();

    expect(fakePlatform.lastSharedText, contains('大阪自由行'));
    expect(fakePlatform.lastSharedSubject, contains('大阪自由行'));
  });

  testWidgets(
      'Overview budget, Analytics export, Recurring screen, and Settings demo + backup round-trip',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final fakePlatform = _FakeLocalPlatformActions();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localPlatformActionsProvider.overrideWithValue(fakePlatform),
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

    // 1. Set monthly budget directly from Overview card
    await tester.ensureVisible(find.text('設定每月支出預算'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('設定每月支出預算'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.labelText?.startsWith('每月總支出上限') ?? false),
      ),
      '8000',
    );
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();

    expect(find.text('每月支出預算'), findsOneWidget);
    expect(find.textContaining('預算正常'), findsOneWidget);

    // 2. Navigate to Recurring screen
    expect(find.text('分類支出排行'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('每月定期記帳'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('每月定期記帳'));
    await tester.pumpAndSettle();
    expect(find.text('定期自動記帳'), findsOneWidget);
    expect(find.text('檢查到期'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 3. Switch to dedicated Analytics bottom tab, verify Category Breakdown + Trends, and export annual CSV
    await tester.tap(find.text('分析').last);
    await tester.pumpAndSettle();
    expect(find.text('分類支出排行'), findsOneWidget);

    final analyticsScrollable = find
        .descendant(
          of: find.byType(AnalyticsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('淨資產走勢'),
      200,
      scrollable: analyticsScrollable,
    );
    expect(find.text('淨資產走勢'), findsOneWidget);

    await tester.tap(find.text('年度報表與匯出'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('匯出年度 CSV'),
      200,
      scrollable: analyticsScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('匯出年度 CSV'));
    await tester.pumpAndSettle();
    expect(fakePlatform.lastSavedFilename, endsWith('.csv'));
    expect(fakePlatform.lastSavedContent, isNotEmpty);

    await tester.tap(find.text('總覽').last);
    await tester.pumpAndSettle();

    // 4. Open Settings, load HK demo data, export v1 JSON backup, and restore
    await tester.tap(find.byTooltip('設定'));
    await tester.pumpAndSettle();

    final settingsScrollable = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .last;
    await tester.scrollUntilVisible(
      find.text('載入香港示範資料'),
      250,
      scrollable: settingsScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('載入香港示範資料'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認載入'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('匯出備份檔'),
      -200,
      scrollable: settingsScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('匯出備份檔'));
    await tester.pumpAndSettle();

    expect(fakePlatform.lastSavedFilename, endsWith('.json'));
    expect(fakePlatform.lastSavedContent, contains('"schema_version": 1'));

    fakePlatform.textToPick = fakePlatform.lastSavedContent;
    await tester.scrollUntilVisible(
      find.text('從檔案還原'),
      200,
      scrollable: settingsScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('從檔案還原'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認覆蓋還原'));
    await tester.pumpAndSettle();

    expect(find.textContaining('還原完成：'), findsOneWidget);
  });

  testWidgets(
      'Narrow 360px screen renders demo dropdowns in GroupExpense and Recurring sheets without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase(NativeDatabase.memory());
    final fakePlatform = _FakeLocalPlatformActions();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localPlatformActionsProvider.overrideWithValue(fakePlatform),
      ],
    );
    addTearDown(container.dispose);

    await bootstrapPocketLedger(container);
    await container.read(demoServiceProvider).resetAndLoadDemoData(
          currency: 'HKD',
          referenceDate: DateTime(2026, 12, 8),
        );
    container.read(ledgerRevisionProvider.notifier).state++;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Open Groups tab -> demo group -> 新增分帳 (Sync Personal Share dropdowns)
    await tester.tap(find.text('分帳'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('西貢週末聚餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增分帳'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('同步我的份額到個人記帳'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步我的份額到個人記帳'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('扣款帳戶'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('扣款帳戶'), findsOneWidget);
    expect(find.text('支出分類'), findsOneWidget);

    // Select a longer account name from 扣款帳戶 dropdown at 360px width
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<int>, '扣款帳戶'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('PayMe 電子錢包').last);
    await tester.pumpAndSettle();

    // Close GroupExpense sheet and return to Overview
    Navigator.of(tester.element(find.text('新增群組消費'))).pop();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 2. Switch to Overview -> RecurringScreen -> 新增規則 -> monthlyNthWeekday dropdowns
    await tester.tap(find.text('總覽'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('每月定期記帳'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('每月定期記帳'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('新增規則'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('重複週期'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        DropdownButtonFormField<dynamic>,
        '重複週期',
      ).evaluate().isNotEmpty
          ? find.widgetWithText(DropdownButtonFormField<dynamic>, '重複週期')
          : find.text('每月固定幾號').last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('每月第幾個星期幾').last);
    await tester.pumpAndSettle();

    expect(find.text('第幾個'), findsOneWidget);
    expect(find.text('星期幾'), findsOneWidget);
  });

  testWidgets(
      'Narrow 360px M5 E2EE share link creation, QR code, and friend read-only subscription + personal sync',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase(NativeDatabase.memory());
    final fakePlatform = _FakeLocalPlatformActions();
    final fakeShareApi = _WidgetFakeShareApiClient();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localPlatformActionsProvider.overrideWithValue(fakePlatform),
        shareApiClientProvider.overrideWithValue(fakeShareApi),
      ],
    );
    addTearDown(container.dispose);

    await bootstrapPocketLedger(container);
    await container.read(demoServiceProvider).resetAndLoadDemoData(
          currency: 'HKD',
          referenceDate: DateTime(2026, 12, 8),
        );
    container.read(ledgerRevisionProvider.notifier).state++;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Host enables E2EE share link on demo group 西貢週末聚餐
    await tester.tap(find.text('分帳'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('西貢週末聚餐'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('分享唯讀連結'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '你的對外顯示名稱'),
      'Anson',
    );
    await tester.scrollUntilVisible(
      find.text('建立唯讀加密分享連結'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立唯讀加密分享連結'));
    await tester.pumpAndSettle();

    expect(find.byType(QrCodeView), findsOneWidget);
    expect(find.text('已與雲端加密連結同步'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('傳給朋友'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('傳給朋友'));
    await tester.pumpAndSettle();
    expect(fakePlatform.lastSharedText, contains('/s/'));
    expect(fakePlatform.lastSharedText, contains('#k='));

    final urlMatch =
        RegExp(r'https?://[^\s]+#k=[A-Za-z0-9_-]+').firstMatch(
      fakePlatform.lastSharedText!,
    )!;
    fakePlatform.qrToReturn = urlMatch.group(0);

    // Dismiss share modal & return to Groups tab
    Navigator.of(tester.element(find.text('端對端加密・唯讀分享連結'))).pop();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('已加密分享'), findsOneWidget);

    // 2. Friend subscribes via QR scan button & claims '阿明' + auto-syncs personal share
    await tester.tap(find.text('訂閱朋友的唯讀連結／掃描 QR 碼'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('掃描 QR 碼'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入訂閱'));
    await tester.pumpAndSettle();

    expect(find.text('唯讀加密同步 · 群主維護'), findsOneWidget);
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<int?>, '我是這個群組裡的誰？'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('阿明').last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('自動同步我的份額到個人帳本'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自動同步我的份額到個人帳本'));
    await tester.pumpAndSettle();

    expect(find.text('扣款帳戶'), findsOneWidget);
    expect(find.text('支出分類'), findsOneWidget);
  });

  testWidgets('Release mode hides demo data button in SettingsScreen',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localPlatformActionsProvider
            .overrideWithValue(_FakeLocalPlatformActions()),
        enableDemoDataProvider.overrideWithValue(false),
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

    await tester.tap(find.byTooltip('設定'));
    await tester.pumpAndSettle();

    final settingsScrollable = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('資料重置'),
      200,
      scrollable: settingsScrollable,
    );
    await tester.pumpAndSettle();

    expect(find.text('資料重置'), findsOneWidget);
    expect(find.text('清空並重置'), findsOneWidget);
    expect(find.text('示範資料與資料重置'), findsNothing);
    expect(find.text('載入香港示範資料'), findsNothing);
  });

  testWidgets(
      'Narrow 360px QuickEntrySheet switches between 支出, 收入, and 轉帳 without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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

    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('關閉'), findsOneWidget);
    expect(find.byTooltip('文字快捷模式'), findsOneWidget);
    expect(find.byTooltip('掃描收據'), findsNothing);
    expect(find.text('選擇分類'), findsOneWidget);
    expect(find.bySemanticsLabel('分類 餐飲'), findsOneWidget);
    expect(find.bySemanticsLabel('分類 購物'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('分類 薪資'), findsOneWidget);

    await tester.tap(find.text('轉帳'));
    await tester.pumpAndSettle();
    expect(find.text('帳戶轉帳'), findsOneWidget);

    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('關閉'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'FX Calculator preset chips use dark text in Light mode and white text in Dark mode',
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

    await tester.tap(find.text('HKD').first);
    await tester.pumpAndSettle();

    // Light mode: preset chip labels must use dark readable ink, never white.
    final light500 = tester.widget<Text>(find.text('500'));
    final light1000 = tester.widget<Text>(find.text('1,000'));
    expect(light500.style?.color, BentoColors.lightTextPrimary);
    expect(light1000.style?.color, BentoColors.lightTextPrimary);

    // Dark mode: preset chip labels switch to crisp white text.
    container.read(themeModeProvider.notifier).state = ThemeMode.dark;
    await tester.pumpAndSettle();

    final dark500 = tester.widget<Text>(find.text('500'));
    final dark1000 = tester.widget<Text>(find.text('1,000'));
    expect(dark500.style?.color, Colors.white);
    expect(dark1000.style?.color, Colors.white);
  });

  testWidgets(
      'Narrow 360px 6-tab bottom bar centers + between view & action tabs without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
    await container.read(demoServiceProvider).resetAndLoadDemoData(
          currency: 'HKD',
          referenceDate: DateTime(2026, 12, 8),
        );
    container.read(ledgerRevisionProvider.notifier).state++;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('總覽'), findsWidgets);
    expect(find.text('交易'), findsOneWidget);
    expect(find.text('分析'), findsOneWidget);
    expect(find.bySemanticsLabel('快速記帳'), findsOneWidget);
    expect(find.text('收據'), findsOneWidget);
    expect(find.text('分帳'), findsOneWidget);
    expect(find.text('帳戶'), findsOneWidget);
    expect(find.text('分類支出排行'), findsNothing);

    // '+' Quick Entry sits dead-center inline on the same row as the 3-left + 3-right tabs.
    final fabCenter = tester.getCenter(find.bySemanticsLabel('快速記帳'));
    final navAnalyticCenter = tester.getCenter(find.text('分析'));
    final navReceiptCenter = tester.getCenter(find.text('收據'));
    expect((fabCenter.dx - 180.0).abs(), lessThan(0.5));
    expect(navAnalyticCenter.dx, lessThan(fabCenter.dx));
    expect(fabCenter.dx, lessThan(navReceiptCenter.dx));
    expect((fabCenter.dy - navReceiptCenter.dy).abs(), lessThan(18.0));

    await tester.tap(find.text('分析').last);
    await tester.pumpAndSettle();

    expect(find.text('分類支出排行'), findsOneWidget);
    expect(find.text('餐飲'), findsWidgets);
    final analyticsScrollable = find
        .descendant(
          of: find.byType(AnalyticsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('淨資產走勢'),
      200,
      scrollable: analyticsScrollable,
    );
    expect(find.text('淨資產走勢'), findsOneWidget);

    await tester.tap(find.text('收據').last);
    await tester.pumpAndSettle();
    expect(find.text('即時拍照'), findsOneWidget);
  });

  testWidgets(
      'Privacy hide-amounts toggle masks overview, persists hide-on-launch, and keeps QuickEntry readable',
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
    await container.read(demoServiceProvider).resetAndLoadDemoData(
          currency: 'HKD',
          referenceDate: DateTime(2026, 12, 8),
        );
    container.read(ledgerRevisionProvider.notifier).state++;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Unmasked initially: eye icon lives inline beside 帳戶總餘額 (not in AppBar).
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('隱藏金額'),
      ),
      findsNothing,
    );
    expect(find.byTooltip('隱藏金額'), findsOneWidget);
    expect(find.text('••••'), findsNothing);

    // Tap inline eye toggle -> only summary totals mask as ••••; transactions remain visible.
    await tester.tap(find.byTooltip('隱藏金額'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('顯示金額'), findsOneWidget);
    expect(find.text('••••'), findsNWidgets(4));
    await tester.drag(find.byType(RefreshIndicator).first, const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionRowTile), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(TransactionRowTile).first,
        matching: find.text('••••'),
      ),
      findsNothing,
    );
    await tester.drag(find.byType(RefreshIndicator).first, const Offset(0, 450));
    await tester.pumpAndSettle();
    expect(
      await container.read(settingsServiceProvider).getPrivacyHideAmounts(),
      isTrue,
    );

    // Quick Entry sheet stays readable even while privacy mode is active.
    await tester.tap(find.bySemanticsLabel('快速記帳'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('文字快捷模式'), findsOneWidget);
    expect(find.text('餐飲'), findsWidgets);
    await tester.tap(find.byTooltip('關閉'));
    await tester.pumpAndSettle();

    // Tap eye again -> amounts restored.
    await tester.tap(find.byTooltip('顯示金額'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('隱藏金額'), findsOneWidget);
    expect(find.text('••••'), findsNothing);

    // Open Settings and enable "開啟 App 時預設隱藏金額".
    await tester.tap(find.byTooltip('設定'));
    await tester.pumpAndSettle();

    expect(find.text('安全與隱私'), findsOneWidget);
    await tester.ensureVisible(find.text('開啟 App 時預設隱藏金額'));
    await tester.tap(find.text('開啟 App 時預設隱藏金額'));
    await tester.pumpAndSettle();

    expect(container.read(privacyHideOnLaunchProvider), isTrue);
    expect(container.read(privacyHideAmountsProvider), isTrue);
    expect(
      await container.read(settingsServiceProvider).getPrivacyHideOnLaunch(),
      isTrue,
    );
  });

  testWidgets(
      'Biometric cold-start lock hides ledger on failure and unlocks on retry',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final fakeSecurity = _FakeLocalAppSecurity()
      ..queuedOutcomes.addAll([
        BiometricAuthOutcome.failedOrCancelled,
        BiometricAuthOutcome.authenticated,
      ]);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localAppSecurityProvider.overrideWithValue(fakeSecurity),
      ],
    );
    addTearDown(container.dispose);

    await container.read(settingsServiceProvider).setAppLockEnabled(true);
    await bootstrapPocketLedger(container);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Cold-start failed auth keeps lock screen visible with retry prompt.
    expect(fakeSecurity.authCalls, 1);
    expect(container.read(appLockedProvider), isTrue);
    expect(find.text('PocketLedger 已鎖定'), findsOneWidget);
    expect(find.text('驗證未完成，請點擊下方按鈕重試。'), findsOneWidget);

    // Tap unlock -> second auth succeeds and reveals ledger.
    await tester.tap(find.text('立即解鎖'));
    await tester.pumpAndSettle();

    expect(fakeSecurity.authCalls, 2);
    expect(container.read(appLockedProvider), isFalse);
    expect(find.text('PocketLedger 已鎖定'), findsNothing);
    expect(find.text('帳戶總餘額'), findsOneWidget);
  });

  testWidgets(
      'Background privacy shield obscures inactive app and grace period triggers lock',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final fakeSecurity = _FakeLocalAppSecurity();
    var now = DateTime(2026, 12, 14, 12, 0, 0);

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localAppSecurityProvider.overrideWithValue(fakeSecurity),
        appClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);

    await bootstrapPocketLedger(container);
    container.read(backgroundPrivacyShieldProvider.notifier).state = true;
    container.read(appLockEnabledProvider.notifier).state = true;
    container.read(appLockTimeoutProvider.notifier).state =
        AppLockTimeout.oneMinute;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Inactive triggers privacy shield overlay.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('隱私保護中'), findsOneWidget);

    // Paused for 30s (< 60s grace) -> resumes without locking.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('隱私保護中'), findsNothing);
    expect(fakeSecurity.authCalls, 0);
    expect(container.read(appLockedProvider), isFalse);

    // Paused for 65s (>= 60s grace) -> locks and authenticates on resume.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 65));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(fakeSecurity.authCalls, 1);
    expect(container.read(appLockedProvider), isFalse);
  });

  testWidgets(
      'SettingsScreen guards unsupported biometrics, enables lock with timeout, and sets FLAG_SECURE',
      (WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final fakeSecurity = _FakeLocalAppSecurity()..canAuth = false;
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        fxFetcherProvider.overrideWithValue(_TestFxFetcher()),
        offlineOcrScannerProvider.overrideWithValue(_FakeOfflineOcrScanner()),
        localAppSecurityProvider.overrideWithValue(fakeSecurity),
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

    await tester.tap(find.byTooltip('設定'));
    await tester.pumpAndSettle();

    // When biometrics/PIN are unavailable, enabling lock stays false and shows guidance.
    await tester.ensureVisible(find.text('生物辨識／裝置密碼鎖'));
    await tester.tap(find.text('生物辨識／裝置密碼鎖'));
    await tester.pumpAndSettle();
    expect(container.read(appLockEnabledProvider), isFalse);
    expect(
      find.text('目前裝置尚未設定指紋、臉部辨識或系統密碼，請先於系統設定啟用。'),
      findsOneWidget,
    );

    // Once device credential is available, toggling authenticates and reveals timeout selector.
    fakeSecurity.canAuth = true;
    await tester.tap(find.text('生物辨識／裝置密碼鎖'));
    await tester.pumpAndSettle();
    expect(fakeSecurity.authCalls, 1);
    expect(container.read(appLockEnabledProvider), isTrue);
    expect(find.text('自動上鎖延遲'), findsOneWidget);

    await tester.ensureVisible(find.text('5 分鐘後'));
    await tester.tap(find.text('5 分鐘後'));
    await tester.pumpAndSettle();
    expect(container.read(appLockTimeoutProvider), AppLockTimeout.fiveMinutes);
    expect(
      await container.read(settingsServiceProvider).getAppLockTimeout(),
      AppLockTimeout.fiveMinutes,
    );

    // Toggle FLAG_SECURE screenshot protection.
    await tester.ensureVisible(find.text('防止截圖與預覽縮圖'));
    await tester.tap(find.text('防止截圖與預覽縮圖'));
    await tester.pumpAndSettle();
    expect(container.read(screenshotProtectionProvider), isTrue);
    expect(fakeSecurity.lastFlagSecure, isTrue);
  });

  testWidgets(
      'GroupDetailScreen creates foreign-currency expense with live FX preview and remembers currency',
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
    await container.read(fxServiceProvider).upsertExchangeRate(
          fromCurrency: 'JPY',
          toCurrency: 'HKD',
          rate: Decimal.parse('0.052000'),
          source: 'manual',
        );
    await container.read(groupsServiceProvider).createGroup(
          name: '京都自由行',
          memberNames: ['阿明'],
          currency: 'HKD',
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to 分帳 tab and open group detail
    await tester.tap(find.text('分帳'));
    await tester.pumpAndSettle();
    expect(find.text('京都自由行'), findsOneWidget);
    await tester.tap(find.text('京都自由行'));
    await tester.pumpAndSettle();

    // Open Add Group Expense sheet
    await tester.tap(find.text('新增分帳'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '消費說明'),
      '嵐山湯豆腐',
    );
    await tester.tap(find.byKey(const ValueKey('exp_cur_HKD')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('JPY').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, '總金額 (JPY)'),
      '10000',
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('預估換算：JPY 10,000.00 ≈ HK\$ 520.00'), findsOneWidget);

    await tester.ensureVisible(find.text('儲存群組消費'));
    await tester.tap(find.text('儲存群組消費'));
    await tester.pumpAndSettle();

    // Expense row shows foreign badge + original JPY + converted HKD
    expect(find.text('JPY → HKD'), findsOneWidget);
    expect(find.text('JPY 10,000.00'), findsOneWidget);
    expect(find.text('≈ HK\$ 520.00'), findsOneWidget);

    // Reopen Add Group Expense sheet -> last used currency JPY is pre-selected
    await tester.tap(find.text('新增分帳'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exp_cur_JPY')), findsOneWidget);
  });

  testWidgets(
      'Receipt scan shows foreign FX HKD banner and hands off currency to group sheet',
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
    await container.read(groupsServiceProvider).createGroup(
          name: '大阪旅行團',
          memberNames: ['Ken'],
          currency: 'HKD',
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PocketLedgerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to 掃描收據 and verify supported currency notice is shown
    await tester.ensureVisible(find.text('掃描收據'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('掃描收據'));
    await tester.pumpAndSettle();
    expect(find.textContaining('支援自動辨識：HKD、JPY、TWD'), findsOneWidget);

    await tester.ensureVisible(find.text('貼上收據文字'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('貼上收據文字'));
    await tester.pumpAndSettle();

    // First verify estimated-total warning when 合計 line is unreadable
    await tester.enterText(
      find.widgetWithText(TextField, '收據文字內容'),
      '054205 海苔 ¥210\n021006 舞茸 ¥150\n---\n合計 ¥0.402',
    );
    await tester.ensureVisible(find.text('解析收據文字'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解析收據文字'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未清楚辨識到收據「合計」行'), findsOneWidget);
    expect(find.text('360.00'), findsOneWidget);

    // Unchecking an item immediately recalculates the total field & FX preview
    await tester.ensureVisible(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('150.00'), findsOneWidget);
    expect(find.text(r'約合 HK$ 7.80'), findsOneWidget);

    // Then scroll back up and test explicit JPY total + handoff to group expense sheet
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 800));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextField, '收據文字內容'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '收據文字內容'),
      'LAWSON OSAKA\n2026-05-10\nおにぎり ¥1000\n合計 ¥1000',
    );
    await tester.ensureVisible(find.text('解析收據文字'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解析收據文字'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未清楚辨識到收據「合計」行'), findsNothing);

    // Verify JPY detected + HKD conversion banner + handoff to group expense sheet
    expect(find.byKey(const ValueKey('rec_cur_JPY')), findsOneWidget);
    expect(find.text(r'約合 HK$ 52.00'), findsOneWidget);

    await tester.ensureVisible(find.text('帶入群組分帳 →'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('帶入群組分帳 →'));
    await tester.pumpAndSettle();

    expect(find.text('新增群組消費'), findsOneWidget);
    expect(find.byKey(const ValueKey('exp_cur_JPY')), findsOneWidget);
    expect(find.widgetWithText(TextField, '總金額 (JPY)'), findsOneWidget);
    expect(find.text('1000.00'), findsWidgets);
  });
}
