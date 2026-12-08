import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/bento_shared.dart';
import '../fx/fx_calculator_screen.dart';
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
    final showArchived = ref.watch(showArchivedCategoriesProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final fxMetaAsync = ref.watch(fxMetaProvider);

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
                    decoration: const InputDecoration(labelText: '主要結算幣別'),
                    items: [
                      for (final (code, label) in supportedCurrencies)
                        DropdownMenuItem(value: code, child: Text(label)),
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
}
