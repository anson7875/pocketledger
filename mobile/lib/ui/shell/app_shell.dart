import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../features/accounts/accounts_screen.dart';
import '../features/analytics/analytics_screen.dart';
import '../features/fx/fx_calculator_screen.dart';
import '../features/groups/groups_screen.dart';
import '../features/overview/overview_screen.dart';
import '../features/quick_entry/quick_entry_sheet.dart';
import '../features/receipts/receipt_scan_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/transactions/transactions_screen.dart';
import '../theme/bento_theme.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  static const int overviewTabIndex = AppTabs.overview;
  static const int transactionsTabIndex = AppTabs.transactions;
  static const int analyticsTabIndex = AppTabs.analytics;
  static const int receiptTabIndex = AppTabs.receipt;
  static const int groupsTabIndex = AppTabs.groups;
  static const int accountsTabIndex = AppTabs.accounts;

  static const List<String> _tabTitles = [
    '總覽',
    '交易',
    '分析',
    '掃描收據',
    '分帳',
    '帳戶',
  ];

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  StreamSubscription<String>? _deepLinkSub;

  @override
  void initState() {
    super.initState();
    final actions = ref.read(localPlatformActionsProvider);
    _deepLinkSub = actions.deepLinkStream.listen(_handleIncomingDeepLink);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = await actions.getInitialDeepLink();
      if (initial != null && mounted) {
        _handleIncomingDeepLink(initial);
      }
    });
  }

  void _handleIncomingDeepLink(String rawLink) {
    if (!mounted) return;
    ref.read(activeTabProvider.notifier).state = AppShell.groupsTabIndex;
    showSubscribeShareDialog(context, ref, initialUrl: rawLink);
  }

  @override
  void dispose() {
    _deepLinkSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeTab = ref.watch(activeTabProvider);
    final currency = ref.watch(defaultCurrencyProvider);
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: LinearGradient(
                  colors: brightness == Brightness.dark
                      ? BentoColors.heroGradientDark
                      : BentoColors.heroGradientLight,
                ),
              ),
              child: const Icon(
                Icons.account_balance_wallet_rounded,
                size: 15,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                AppShell._tabTitles[activeTab],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: ActionChip(
              avatar: const Icon(Icons.currency_exchange_rounded, size: 14),
              label: Text(
                currency,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.primary,
                ),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FxCalculatorScreen(),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: hideAmounts ? '顯示金額' : '隱藏金額',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: () async {
              final next = !hideAmounts;
              ref.read(privacyHideAmountsProvider.notifier).state = next;
              await ref
                  .read(settingsServiceProvider)
                  .setPrivacyHideAmounts(next);
            },
            icon: Icon(
              hideAmounts
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: '切換深淺色主題',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: () async {
              final nextMode = brightness == Brightness.dark
                  ? ThemeMode.light
                  : ThemeMode.dark;
              ref.read(themeModeProvider.notifier).state = nextMode;
              await ref.read(settingsServiceProvider).setThemeMode(nextMode);
            },
            icon: Icon(
              brightness == Brightness.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: '設定',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SettingsScreen(),
                ),
              );
            },
            icon: const Icon(Icons.settings_outlined, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: IndexedStack(
        index: activeTab,
        children: const [
          OverviewScreen(),
          TransactionsScreen(),
          AnalyticsScreen(embedded: true),
          ReceiptScanScreen(embedded: true),
          GroupsScreen(),
          AccountsScreen(),
        ],
      ),
      bottomNavigationBar: _BottomBentoNavBar(
        activeTab: activeTab,
        onSelectTab: (idx) => ref.read(activeTabProvider.notifier).state = idx,
        onQuickEntryTap: () => showQuickEntrySheet(context),
      ),
    );
  }
}

class _BottomBentoNavBar extends StatelessWidget {
  const _BottomBentoNavBar({
    required this.activeTab,
    required this.onSelectTab,
    required this.onQuickEntryTap,
  });

  final int activeTab;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onQuickEntryTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: brightness == Brightness.dark
            ? BentoColors.darkChrome
            : BentoColors.lightSurface,
        border: Border(
          top: BorderSide(color: BentoColors.cardBorderColor(brightness)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Row(
            children: [
              // Left 3 tabs: View & Insights
              _NavItem(
                icon: Icons.home_rounded,
                label: '總覽',
                selected: activeTab == AppShell.overviewTabIndex,
                onTap: () => onSelectTab(AppShell.overviewTabIndex),
              ),
              _NavItem(
                icon: Icons.swap_vert_rounded,
                label: '交易',
                selected: activeTab == AppShell.transactionsTabIndex,
                onTap: () => onSelectTab(AppShell.transactionsTabIndex),
              ),
              _NavItem(
                icon: Icons.insights_rounded,
                label: '分析',
                selected: activeTab == AppShell.analyticsTabIndex,
                onTap: () => onSelectTab(AppShell.analyticsTabIndex),
              ),
              // Center '+' Quick Entry button (dead-center of 7 slots)
              Expanded(
                child: Center(
                  child: GestureDetector(
                    onTap: onQuickEntryTap,
                    child: Semantics(
                      button: true,
                      label: '快速記帳',
                      excludeSemantics: true,
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: brightness == Brightness.dark
                                ? [
                                    BentoColors.darkEmeraldDeep,
                                    const Color(0xFF14B8A6),
                                  ]
                                : [
                                    const Color(0xFF1E1B4B),
                                    BentoColors.lightEmerald,
                                  ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: colorScheme.primary.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          size: 24,
                          color: brightness == Brightness.dark
                              ? BentoColors.darkScaffold
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Right 3 tabs: Actions & Management
              _NavItem(
                icon: Icons.document_scanner_outlined,
                label: '收據',
                selected: activeTab == AppShell.receiptTabIndex,
                onTap: () => onSelectTab(AppShell.receiptTabIndex),
              ),
              _NavItem(
                icon: Icons.group_outlined,
                label: '分帳',
                selected: activeTab == AppShell.groupsTabIndex,
                onTap: () => onSelectTab(AppShell.groupsTabIndex),
              ),
              _NavItem(
                icon: Icons.account_balance_wallet_outlined,
                label: '帳戶',
                selected: activeTab == AppShell.accountsTabIndex,
                onTap: () => onSelectTab(AppShell.accountsTabIndex),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fg = selected ? colorScheme.primary : colorScheme.onSurfaceVariant;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primaryContainer.withValues(alpha: 0.6)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
