import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/bento_shared.dart';

class MerchantRulesScreen extends ConsumerWidget {
  const MerchantRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(merchantRulesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '商戶自動分類規則',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: '新增規則',
              onPressed: () => _showAddRuleDialog(context, ref),
              icon: const Icon(Icons.add_rounded),
            ),
          ),
        ],
      ),
      body: rulesAsync.when(
        data: (rules) {
          if (rules.isEmpty) {
            return const Center(child: Text('目前沒有商戶分類規則。'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: rules.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, idx) {
              final rule = rules[idx];
              return Card(
                child: ListTile(
                  title: Text(
                    rule.keyword,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '分類：${rule.categoryName} · ${rule.isSystem ? '內建規則' : '自訂規則'}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    tooltip: '刪除規則',
                    onPressed: () async {
                      try {
                        await ref
                            .read(merchantRulesServiceProvider)
                            .deleteMerchantRule(rule.id);
                        bumpLedgerRevision(ref);
                        if (context.mounted) {
                          showAppSnackBar(
                            context,
                            '已刪除規則「${rule.keyword}」',
                          );
                        }
                      } on DomainError catch (exc) {
                        if (context.mounted) {
                          showAppSnackBar(context, exc.message, isError: true);
                        }
                      }
                    },
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('載入規則失敗：$err')),
      ),
    );
  }

  Future<void> _showAddRuleDialog(BuildContext context, WidgetRef ref) async {
    final allCats = await ref.read(activeCategoriesProvider.future);
    final expenseCats = allCats
        .where((c) => c.categoryType == CategoryType.expense.value)
        .toList(growable: false);
    if (!context.mounted) {
      return;
    }
    if (expenseCats.isEmpty) {
      showAppSnackBar(context, '請先建立至少一個支出分類。', isError: true);
      return;
    }

    final keywordController = TextEditingController();
    var selectedCatId = expenseCats.first.id;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('新增商戶分類規則'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: keywordController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '商戶或品項關鍵字',
                  hintText: '例：壽司郎',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: selectedCatId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '對應支出分類'),
                items: [
                  for (final Category cat in expenseCats)
                    DropdownMenuItem(
                      value: cat.id,
                      child: Text(
                        cat.name,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setDialogState(() => selectedCatId = val);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('新增'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) {
      keywordController.dispose();
      return;
    }

    try {
      await ref.read(merchantRulesServiceProvider).createMerchantRule(
            keyword: keywordController.text,
            categoryId: selectedCatId,
          );
      bumpLedgerRevision(ref);
      if (context.mounted) {
        showAppSnackBar(context, '已新增商戶分類規則');
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      keywordController.dispose();
    }
  }
}
