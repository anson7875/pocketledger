import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../features/accounts/accounts_screen.dart';
import '../features/overview/overview_screen.dart';
import '../features/quick_entry/quick_entry_sheet.dart';
import '../features/settings/settings_screen.dart';
import '../features/transactions/transactions_screen.dart';
import '../theme/bento_theme.dart';
import '../widgets/bento_shared.dart';

class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  static const List<String> _tabTitles = [
    '總覽',
    '交易',
    '分帳',
    '帳戶',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(activeTabProvider);
    final currency = ref.watch(defaultCurrencyProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: LinearGradient(
                  colors: brightness == Brightness.dark
                      ? BentoColors.heroGradientDark
                      : BentoColors.heroGradientLight,
                ),
              ),
              child: const Icon(
                Icons.account_balance_wallet_rounded,
                size: 16,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              _tabTitles[activeTab],
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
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
              onPressed: () =>
                  showAppSnackBar(context, '匯率計算機與即時匯率更新將於 M2 上線'),
            ),
          ),
          IconButton(
            tooltip: '切換深淺色主題',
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
            tooltip: '重新整理',
            onPressed: () => bumpLedgerRevision(ref),
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
          IconButton(
            tooltip: '設定',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SettingsScreen(),
                ),
              );
            },
            icon: const Icon(Icons.settings_outlined, size: 20),
          ),
        ],
      ),
      body: IndexedStack(
        index: activeTab,
        children: const [
          OverviewScreen(),
          TransactionsScreen(),
          _GroupsComingSoonTab(),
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
              _NavItem(
                icon: Icons.home_rounded,
                label: '總覽',
                selected: activeTab == 0,
                onTap: () => onSelectTab(0),
              ),
              _NavItem(
                icon: Icons.swap_vert_rounded,
                label: '交易',
                selected: activeTab == 1,
                onTap: () => onSelectTab(1),
              ),
              Expanded(
                child: Center(
                  child: GestureDetector(
                    onTap: onQuickEntryTap,
                    child: Semantics(
                      button: true,
                      label: '快速記帳',
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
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
                          size: 26,
                          color: brightness == Brightness.dark
                              ? BentoColors.darkScaffold
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _NavItem(
                icon: Icons.group_outlined,
                label: '分帳',
                selected: activeTab == 2,
                onTap: () => onSelectTab(2),
              ),
              _NavItem(
                icon: Icons.account_balance_wallet_outlined,
                label: '帳戶',
                selected: activeTab == 3,
                onTap: () => onSelectTab(3),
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
        borderRadius: BorderRadius.circular(16),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primaryContainer.withValues(alpha: 0.6)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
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

class _GroupsComingSoonTab extends StatelessWidget {
  const _GroupsComingSoonTab();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '即將推出 · M4',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '群組分帳與最少結算計畫',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  '將於 M4 完整整合均分／指定金額／份數分攤、個人分帳連動與 v1 JSON 備份互通；M5 規劃端對端加密即時分組同步。',
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
