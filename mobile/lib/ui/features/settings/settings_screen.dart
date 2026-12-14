import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/app_security.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../theme/category_visuals.dart';
import '../../widgets/bento_shared.dart';
import '../analytics/analytics_screen.dart';
import '../fx/fx_calculator_screen.dart';
import '../recurring/recurring_screen.dart';
import 'merchant_rules_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  CategoryType _categoryTab = CategoryType.expense;

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final baseCurrency = ref.watch(defaultCurrencyProvider);
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final hideOnLaunch = ref.watch(privacyHideOnLaunchProvider);
    final appLockEnabled = ref.watch(appLockEnabledProvider);
    final appLockTimeout = ref.watch(appLockTimeoutProvider);
    final backgroundShield = ref.watch(backgroundPrivacyShieldProvider);
    final screenshotProtection = ref.watch(screenshotProtectionProvider);
    final showArchived = ref.watch(showArchivedCategoriesProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final fxMetaAsync = ref.watch(fxMetaProvider);
    final budgetAsync = ref.watch(monthlyBudgetProvider);
    final enableDemoData = ref.watch(enableDemoDataProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '設定與分類',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '外觀與顯示幣別',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('跟隨系統'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('淺色'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text('深色'),
                      ),
                    ],
                    selected: {themeMode},
                    onSelectionChanged: (sel) async {
                      final next = sel.first;
                      ref.read(themeModeProvider.notifier).state = next;
                      await ref.read(settingsServiceProvider).setThemeMode(next);
                    },
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: ValueKey(baseCurrency),
                    initialValue: baseCurrency,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '主要結算幣別'),
                    items: [
                      for (final (code, label) in supportedCurrencies)
                        DropdownMenuItem(
                          value: code,
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (val) async {
                      if (val == null) {
                        return;
                      }
                      final saved = await ref
                          .read(settingsServiceProvider)
                          .setDefaultCurrency(val);
                      await ref
                          .read(fxServiceProvider)
                          .seedDefaultExchangeRates(baseCurrency: saved);
                      ref.read(defaultCurrencyProvider.notifier).state = saved;
                      bumpLedgerRevision(ref);
                      if (context.mounted) {
                        showAppSnackBar(context, '主要幣別已更新為 $saved');
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    '安全與隱私',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                SwitchListTile(
                  secondary: Icon(
                    hideAmounts
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  title: const Text(
                    '隱藏所有金額',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '將總覽、帳戶、交易與圖表金額遮蔽為 ••••',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: hideAmounts,
                  onChanged: (val) async {
                    ref.read(privacyHideAmountsProvider.notifier).state = val;
                    await ref
                        .read(settingsServiceProvider)
                        .setPrivacyHideAmounts(val);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.shield_outlined),
                  title: const Text(
                    '開啟 App 時預設隱藏金額',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '每次啟動 PocketLedger 時自動開啟金額遮蔽',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: hideOnLaunch,
                  onChanged: (val) async {
                    ref.read(privacyHideOnLaunchProvider.notifier).state = val;
                    final settingsSvc = ref.read(settingsServiceProvider);
                    await settingsSvc.setPrivacyHideOnLaunch(val);
                    if (val) {
                      ref.read(privacyHideAmountsProvider.notifier).state =
                          true;
                      await settingsSvc.setPrivacyHideAmounts(true);
                    }
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded),
                  title: const Text(
                    '生物辨識／裝置密碼鎖',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '啟動或從背景返回時要求指紋、Face ID 或系統密碼',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: appLockEnabled,
                  onChanged: (val) => _handleToggleAppLock(context, val),
                ),
                if (appLockEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '自動上鎖延遲',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<AppLockTimeout>(
                            segments: [
                              for (final opt in AppLockTimeout.values)
                                ButtonSegment<AppLockTimeout>(
                                  value: opt,
                                  label: Text(
                                    opt.labelZh,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                            selected: {appLockTimeout},
                            onSelectionChanged: (sel) async {
                              final next = sel.first;
                              ref.read(appLockTimeoutProvider.notifier).state =
                                  next;
                              await ref
                                  .read(settingsServiceProvider)
                                  .setAppLockTimeout(next);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.blur_on_rounded),
                  title: const Text(
                    '背景切換防窺遮罩',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '切換至背景或多工畫面時模糊遮蔽帳務內容',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: backgroundShield,
                  onChanged: (val) async {
                    ref.read(backgroundPrivacyShieldProvider.notifier).state =
                        val;
                    await ref
                        .read(settingsServiceProvider)
                        .setBackgroundPrivacyShield(val);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.screenshot_monitor_outlined),
                  title: const Text(
                    '防止截圖與預覽縮圖',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '啟用系統 FLAG_SECURE 阻擋螢幕截圖與系統縮圖（Android）',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: screenshotProtection,
                  onChanged: (val) async {
                    ref.read(screenshotProtectionProvider.notifier).state = val;
                    await ref
                        .read(settingsServiceProvider)
                        .setScreenshotProtection(val);
                    await ref.read(localAppSecurityProvider).setFlagSecure(val);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '多幣別與匯率快照',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const FxCalculatorScreen(),
                            ),
                          );
                        },
                        icon: const Icon(
                          Icons.currency_exchange_rounded,
                          size: 16,
                        ),
                        label: const Text('匯率計算機'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  fxMetaAsync.when(
                    data: (meta) {
                      final dateLabel = meta.latestAsOfDate != null
                          ? IsoDateTextConverter.formatIsoDate(
                              meta.latestAsOfDate!,
                            )
                          : '尚無';
                      final srcLabel = switch (meta.latestSource) {
                        'api' => '即時 API',
                        'manual' => '手動設定',
                        'seed' => '內建種子',
                        _ => '未知',
                      };
                      return Text(
                        '目前快取 ${meta.rateCount} 組兌 $baseCurrency 匯率（最新：$dateLabel · $srcLabel）。',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      );
                    },
                    loading: () => const Text('讀取匯率快照中…'),
                    error: (err, _) => Text('載入匯率資訊失敗：$err'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text(
                '商戶自動分類規則',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              subtitle: const Text('管理收據掃描時的商戶關鍵字對應分類'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MerchantRulesScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.savings_outlined),
                  title: const Text(
                    '每月支出預算',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  subtitle: budgetAsync.when(
                    data: (budget) => Text(
                      budget != null
                          ? '目前上限：${formatDisplayMoney(budget, currency: baseCurrency, hideAmounts: hideAmounts)}'
                          : '尚未設定每月預算',
                    ),
                    loading: () => const Text('讀取預算中…'),
                    error: (_, _) => const Text('讀取預算失敗'),
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () => _showBudgetDialog(
                    context,
                    baseCurrency,
                    budgetAsync.valueOrNull,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.event_repeat_rounded),
                  title: const Text(
                    '每月定期自動記帳規則',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text('管理每月固定日期／星期／每週自動入帳'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const RecurringScreen(),
                      ),
                    );
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.insights_rounded),
                  title: const Text(
                    '財務分析與年度報表',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text('查看淨資產走勢與匯出年度 CSV／JSON'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AnalyticsScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'v1 JSON 備份與還原（相容電腦版）',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '匯出完整帳務、分帳、規則與匯率快照，可直接與電腦版 PocketLedger 雙向互通。',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () =>
                              _exportBackupFile(context, baseCurrency),
                          icon: const Icon(Icons.download_outlined, size: 16),
                          label: const Text('匯出備份檔'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _restoreBackupFromFile(context),
                          icon: const Icon(Icons.upload_file_outlined, size: 16),
                          label: const Text('從檔案還原'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => _restoreBackupFromPaste(context),
                    icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                    label: const Text('貼上 JSON 內容還原'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const _ShareServerSettingsCard(),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    enableDemoData ? '示範資料與資料重置' : '資料重置',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (enableDemoData)
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () =>
                                _loadDemoData(context, baseCurrency),
                            icon: const Icon(
                              Icons.auto_fix_high_rounded,
                              size: 16,
                            ),
                            label: const Text('載入香港示範資料'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _resetAllData(context, baseCurrency),
                            icon: const Icon(
                              Icons.restart_alt_rounded,
                              size: 16,
                            ),
                            label: const Text('清空並重置'),
                          ),
                        ),
                      ],
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => _resetAllData(context, baseCurrency),
                      icon: const Icon(
                        Icons.restart_alt_rounded,
                        size: 16,
                      ),
                      label: const Text('清空並重置'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '分類管理',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _showCategoryDialog(context),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('新增分類'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<CategoryType>(
                    segments: const [
                      ButtonSegment(
                        value: CategoryType.expense,
                        label: Text('支出分類'),
                      ),
                      ButtonSegment(
                        value: CategoryType.income,
                        label: Text('收入分類'),
                      ),
                    ],
                    selected: {_categoryTab},
                    onSelectionChanged: (sel) {
                      setState(() => _categoryTab = sel.first);
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      const Text(
                        '顯示已封存',
                        style: TextStyle(fontSize: 12),
                      ),
                      Switch(
                        value: showArchived,
                        onChanged: (val) => ref
                            .read(showArchivedCategoriesProvider.notifier)
                            .state = val,
                      ),
                    ],
                  ),
                  categoriesAsync.when(
                    data: (all) {
                      final filtered = all
                          .where((c) => c.categoryType == _categoryTab.value)
                          .toList(growable: false);
                      if (filtered.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: Text('目前沒有符合條件的分類。')),
                        );
                      }
                      return Column(
                        children: [
                          for (final cat in filtered)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CategoryIconBadge(
                                visual: categoryVisualForName(
                                  cat.name,
                                  isIncome: cat.categoryType ==
                                      CategoryType.income.value,
                                ),
                                size: 36,
                                iconSize: 18,
                                borderRadius: 10,
                              ),
                              title: Text(
                                cat.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: cat.isArchived
                                  ? const Text('已封存')
                                  : (cat.isSystem
                                      ? const Text('內建分類')
                                      : null),
                              trailing: PopupMenuButton<String>(
                                onSelected: (action) =>
                                    _handleCategoryAction(cat, action),
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'rename',
                                    child: Text('重新命名'),
                                  ),
                                  PopupMenuItem(
                                    value: cat.isArchived
                                        ? 'unarchive'
                                        : 'archive',
                                    child: Text(
                                      cat.isArchived ? '恢復啟用' : '封存分類',
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text('刪除（僅未使用的分類）'),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                    loading: () => const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (err, _) => Text('載入分類失敗：$err'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCategoryDialog(
    BuildContext context, {
    Category? existing,
  }) async {
    final controller = TextEditingController(text: existing?.name ?? '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? '新增${_categoryTab.labelZh}分類' : '重新命名分類'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '分類名稱'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('儲存'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      controller.dispose();
      return;
    }

    try {
      final service = ref.read(categoriesServiceProvider);
      if (existing == null) {
        await service.createCategory(
          name: controller.text,
          categoryType: _categoryTab,
        );
      } else {
        await service.updateCategory(existing.id, name: controller.text);
      }
      bumpLedgerRevision(ref);
      if (mounted) {
        showAppSnackBar(
          this.context,
          existing == null ? '已新增分類' : '已更新分類名稱',
        );
      }
    } on DomainError catch (e) {
      if (mounted) {
        showAppSnackBar(this.context, e.message, isError: true);
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _handleCategoryAction(Category cat, String action) async {
    final service = ref.read(categoriesServiceProvider);
    try {
      switch (action) {
        case 'rename':
          await _showCategoryDialog(context, existing: cat);
        case 'archive':
          await service.archiveCategory(cat.id);
          bumpLedgerRevision(ref);
          if (mounted) {
            showAppSnackBar(context, '已封存分類「${cat.name}」');
          }
        case 'unarchive':
          await service.unarchiveCategory(cat.id);
          bumpLedgerRevision(ref);
          if (mounted) {
            showAppSnackBar(context, '已恢復分類「${cat.name}」');
          }
        case 'delete':
          await service.deleteCategory(cat.id);
          bumpLedgerRevision(ref);
          if (mounted) {
            showAppSnackBar(context, '已刪除分類「${cat.name}」');
          }
      }
    } on DomainError catch (e) {
      if (mounted) {
        showAppSnackBar(context, e.message, isError: true);
      }
    }
  }

  Future<void> _showBudgetDialog(
    BuildContext context,
    String baseCurrency,
    Decimal? existing,
  ) async {
    final res = await showTextPromptDialog(
      context,
      title: '設定每月支出預算',
      initialValue: existing != null ? formatMoneyString(existing) : '',
      labelText: '每月預算 ($baseCurrency)',
      hintText: '8000.00',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      confirmLabel: '儲存',
      confirmAction: 'save',
      extraActionLabel: existing != null ? '清除預算' : null,
      extraActionValue: existing != null ? 'clear' : null,
    );
    if (res == null) {
      return;
    }
    try {
      if (res.action == 'save') {
        await ref.read(budgetServiceProvider).setMonthlyBudget(res.text);
        bumpLedgerRevision(ref);
        if (mounted) {
          showAppSnackBar(this.context, '已更新每月預算');
        }
      } else if (res.action == 'clear') {
        await ref.read(budgetServiceProvider).clearMonthlyBudget();
        bumpLedgerRevision(ref);
        if (mounted) {
          showAppSnackBar(this.context, '已清除每月預算');
        }
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _exportBackupFile(
    BuildContext context,
    String baseCurrency,
  ) async {
    try {
      final jsonStr = await ref
          .read(backupServiceProvider)
          .exportBackupJson(currency: baseCurrency);
      final todayIso = IsoDateTextConverter.formatIsoDate(DateTime.now());
      final saved = await ref.read(localPlatformActionsProvider).saveTextFile(
            filename: 'pocketledger_backup_$todayIso.json',
            mimeType: 'application/json',
            content: jsonStr,
          );
      if (mounted && saved) {
        showAppSnackBar(this.context, '已匯出 v1 JSON 備份檔');
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _restoreBackupFromFile(BuildContext context) async {
    try {
      final rawJson =
          await ref.read(localPlatformActionsProvider).pickTextFile();
      if (!mounted || rawJson == null) {
        return;
      }
      await _confirmAndRestoreJson(this.context, rawJson);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _restoreBackupFromPaste(BuildContext context) async {
    final res = await showTextPromptDialog(
      context,
      title: '貼上 JSON 備份還原',
      hintText: '{"schema_version": 1, ...}',
      autofocus: false,
      maxLines: 8,
      confirmLabel: '檢查並還原',
    );
    if (res != null && mounted) {
      await _confirmAndRestoreJson(this.context, res.text);
    }
  }

  Future<void> _confirmAndRestoreJson(
    BuildContext context,
    String rawJson,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('確認覆蓋現有資料？'),
        content: const Text('還原 v1 JSON 備份會清空並取代目前手機上的所有本地帳務與分帳紀錄。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('確認覆蓋還原'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    try {
      final summary =
          await ref.read(backupServiceProvider).restoreBackupJson(rawJson);
      if (summary.restoredCurrency != null) {
        ref.read(defaultCurrencyProvider.notifier).state =
            summary.restoredCurrency!;
      }
      bumpLedgerRevision(ref);
      if (mounted) {
        showAppSnackBar(
          this.context,
          '還原完成：${summary.accountsRestored} 帳戶、${summary.transactionsRestored} 交易、${summary.groupsRestored} 群組',
        );
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _loadDemoData(BuildContext context, String baseCurrency) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('載入香港示範資料？'),
        content: const Text('這會取代目前所有本地紀錄，建立帳戶、收支、分帳群組、定期規則與預算範例。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('確認載入'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      final summary = await ref
          .read(demoServiceProvider)
          .resetAndLoadDemoData(currency: baseCurrency);
      bumpLedgerRevision(ref);
      if (mounted) {
        showAppSnackBar(
          this.context,
          '已載入示範資料（${summary.accountsCreated} 帳戶 · ${summary.transactionsCreated} 筆交易 · ${summary.groupsCreated} 分帳群組）',
        );
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _resetAllData(BuildContext context, String baseCurrency) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('清空所有帳務資料？'),
        content: const Text('確定要清除所有本地交易、帳戶與分帳，重置為預設分類與現金帳戶嗎？此動作無法復原。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('確認清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await ref
          .read(demoServiceProvider)
          .clearAllDataToDefault(defaultCurrency: baseCurrency);
      bumpLedgerRevision(ref);
      if (mounted) {
        showAppSnackBar(this.context, '已重置為初始預設狀態');
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(this.context, exc.message, isError: true);
      }
    }
  }

  Future<void> _handleToggleAppLock(
    BuildContext context,
    bool nextEnabled,
  ) async {
    final security = ref.read(localAppSecurityProvider);
    final settingsSvc = ref.read(settingsServiceProvider);

    if (nextEnabled) {
      final supported = await security.canAuthenticate();
      if (!supported) {
        if (context.mounted) {
          showAppSnackBar(
            context,
            '目前裝置尚未設定指紋、臉部辨識或系統密碼，請先於系統設定啟用。',
            isError: true,
          );
        }
        return;
      }
      ref.read(appSecurityAuthInProgressProvider.notifier).state = true;
      BiometricAuthOutcome outcome;
      try {
        outcome = await security.authenticate(reason: '請驗證身分以啟用應用程式鎖定');
      } finally {
        if (mounted) {
          ref.read(appSecurityAuthInProgressProvider.notifier).state = false;
        }
      }
      if (!mounted) {
        return;
      }
      if (outcome != BiometricAuthOutcome.authenticated) {
        if (context.mounted) {
          showAppSnackBar(context, '身分驗證未通過，未啟用應用程式鎖定。', isError: true);
        }
        return;
      }
      await settingsSvc.setAppLockEnabled(true);
      if (!mounted) {
        return;
      }
      ref.read(appLockEnabledProvider.notifier).state = true;
      if (context.mounted) {
        showAppSnackBar(context, '已啟用生物辨識／裝置密碼鎖');
      }
      return;
    }

    final supported = await security.canAuthenticate();
    if (supported) {
      ref.read(appSecurityAuthInProgressProvider.notifier).state = true;
      BiometricAuthOutcome outcome;
      try {
        outcome = await security.authenticate(reason: '請驗證身分以關閉應用程式鎖定');
      } finally {
        if (mounted) {
          ref.read(appSecurityAuthInProgressProvider.notifier).state = false;
        }
      }
      if (!mounted) {
        return;
      }
      if (outcome != BiometricAuthOutcome.authenticated) {
        if (context.mounted) {
          showAppSnackBar(context, '身分驗證未通過，維持開啟鎖定。', isError: true);
        }
        return;
      }
    }

    await settingsSvc.setAppLockEnabled(false);
    if (!mounted) {
      return;
    }
    ref.read(appLockEnabledProvider.notifier).state = false;
    ref.read(appLockedProvider.notifier).state = false;
    if (context.mounted) {
      showAppSnackBar(context, '已關閉生物辨識／裝置密碼鎖');
    }
  }
}

class _ShareServerSettingsCard extends ConsumerWidget {
  const _ShareServerSettingsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverUrlAsync = ref.watch(shareServerBaseUrlProvider);
    final serverUrl = serverUrlAsync.valueOrNull ?? '';
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '唯讀分享伺服器（Cloudflare Worker）',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              '僅存放端對端加密密文與雜湊權杖；預設連線至 https://pocketledger-share.anson7875.workers.dev，也可隨時切換為其他 Cloudflare Worker 或本機測試網址。',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              serverUrl.isEmpty ? '載入中...' : serverUrl,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final res = await showTextPromptDialog(
                      context,
                      title: '設定唯讀分享伺服器網址',
                      initialValue: serverUrl,
                      labelText: '伺服器網址',
                      hintText: 'https://pocketledger-share.<帳號>.workers.dev',
                    );
                    if (res == null) return;
                    try {
                      await ref
                          .read(shareSyncServiceProvider)
                          .setShareServerBaseUrl(res.text);
                      bumpLedgerRevision(ref);
                      if (context.mounted) {
                        showAppSnackBar(context, '已更新分享伺服器網址');
                      }
                    } on DomainError catch (exc) {
                      if (context.mounted) {
                        showAppSnackBar(context, exc.message, isError: true);
                      }
                    }
                  },
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('變更網址'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      final ok = await ref
                          .read(shareSyncServiceProvider)
                          .testServerHealth();
                      if (context.mounted) {
                        showAppSnackBar(
                          context,
                          ok
                              ? '分享伺服器連線正常！'
                              : '伺服器回應異常，請檢查分享伺服器網址或網路連線。',
                          isError: !ok,
                        );
                      }
                    } on DomainError catch (exc) {
                      if (context.mounted) {
                        showAppSnackBar(context, exc.message, isError: true);
                      }
                    }
                  },
                  icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
                  label: const Text('測試連線'),
                ),
                TextButton(
                  onPressed: () async {
                    await ref
                        .read(shareSyncServiceProvider)
                        .resetShareServerBaseUrl();
                    bumpLedgerRevision(ref);
                    if (context.mounted) {
                      showAppSnackBar(context, '已重設為預設雲端分享伺服器');
                    }
                  },
                  child: const Text('重設預設'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
