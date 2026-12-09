import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/overview.dart';
import '../../../providers/app_providers.dart';
import '../../../services/transactions_service.dart';
import '../../widgets/bento_shared.dart';
import '../quick_entry/quick_entry_sheet.dart';

class TransactionsScreen extends ConsumerWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(selectedMonthProvider);
    final filter = ref.watch(transactionsFilterProvider);
    final txsAsync = ref.watch(transactionsProvider);
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);

    final (year, monthNum) = parseMonthParam(month);
    final prevMonth = shiftMonth(year, monthNum, -1);
    final nextMonth = shiftMonth(year, monthNum, 1);

    return RefreshIndicator(
      onRefresh: () async {
        await triggerFxRefresh(ref, force: false);
        bumpLedgerRevision(ref);
        await ref.read(transactionsProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          MonthSwitcherCapsule(
            month: month,
            onPrev: () =>
                ref.read(selectedMonthProvider.notifier).state = prevMonth,
            onNext: () =>
                ref.read(selectedMonthProvider.notifier).state = nextMonth,
          ),
          const SizedBox(height: 12),
          // Transaction Type Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('全部'),
                  selected: filter.transactionType == null,
                  onSelected: (_) {
                    ref.read(transactionsFilterProvider.notifier).state =
                        filter.copyWith(clearTransactionType: true);
                  },
                ),
                const SizedBox(width: 8),
                for (final type in TransactionType.values) ...[
                  FilterChip(
                    label: Text(type.labelZh),
                    selected: filter.transactionType == type,
                    onSelected: (_) {
                      ref.read(transactionsFilterProvider.notifier).state =
                          filter.copyWith(transactionType: type);
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Account & Category Dropdown Filters
          Row(
            children: [
              Expanded(
                child: accountsAsync.maybeWhen(
                  data: (accounts) => DropdownButtonFormField<int?>(
                    key: ValueKey('acc_${filter.accountId}'),
                    initialValue: accounts.any((a) => a.id == filter.accountId)
                        ? filter.accountId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '帳戶篩選',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text(
                          '全部帳戶',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      for (final acc in accounts)
                        DropdownMenuItem<int?>(
                          value: acc.id,
                          child: Text(
                            acc.name,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      ref.read(transactionsFilterProvider.notifier).state =
                          val == null
                              ? filter.copyWith(clearAccountId: true)
                              : filter.copyWith(accountId: val);
                    },
                  ),
                  orElse: () => const SizedBox.shrink(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: categoriesAsync.maybeWhen(
                  data: (categories) => DropdownButtonFormField<int?>(
                    key: ValueKey('cat_${filter.categoryId}'),
                    initialValue: categories.any((c) => c.id == filter.categoryId)
                        ? filter.categoryId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '分類篩選',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text(
                          '全部分類',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      for (final cat in categories)
                        DropdownMenuItem<int?>(
                          value: cat.id,
                          child: Text(
                            cat.name,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      ref.read(transactionsFilterProvider.notifier).state =
                          val == null
                              ? filter.copyWith(clearCategoryId: true)
                              : filter.copyWith(categoryId: val);
                    },
                  ),
                  orElse: () => const SizedBox.shrink(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: txsAsync.when(
                data: (txs) {
                  if (txs.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          '此篩選條件下尚無交易紀錄。',
                          style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  }
                  return Column(
                    children: [
                      for (final tx in txs)
                        TransactionRowTile(
                          tx: tx,
                          onTap: () => showQuickEntrySheet(
                            context,
                            initialTransaction: tx,
                          ),
                          onDelete: () =>
                              _confirmDelete(context, ref, tx),
                        ),
                    ],
                  );
                },
                loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (err, _) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('載入交易失敗：$err'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TransactionView tx,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('刪除交易紀錄'),
        content: Text(
          '確定要刪除「${tx.note.isNotEmpty ? tx.note : (tx.categoryName ?? tx.transactionType.labelZh)}」嗎？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      return;
    }
    try {
      await ref.read(transactionsServiceProvider).deleteTransaction(tx.id);
      bumpLedgerRevision(ref);
      if (context.mounted) {
        showAppSnackBar(context, '已刪除交易紀錄');
      }
    } on DomainError catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, e.message, isError: true);
      }
    }
  }
}
