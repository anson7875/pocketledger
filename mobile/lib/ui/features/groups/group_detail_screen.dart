import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../domain/settlements.dart';
import '../../../domain/splitting.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../../services/groups_service.dart';
import '../../../services/settlements_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';
import 'share_group_sheet.dart';

class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({super.key, required this.groupId});

  final int groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(groupDetailProvider(groupId));
    final settlementsAsync = ref.watch(groupSettlementsProvider(groupId));
    final shareLink = ref.watch(groupShareLinkProvider(groupId)).valueOrNull;

    return detailAsync.when(
      data: (detail) {
        return Scaffold(
          appBar: AppBar(
            title: Text(
              detail.name,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              IconButton(
                tooltip: shareLink != null ? '管理唯讀分享連結' : '分享唯讀連結',
                onPressed: () => showShareGroupSheet(context, detail),
                icon: Icon(
                  shareLink != null
                      ? Icons.qr_code_2_rounded
                      : Icons.share_outlined,
                  size: 20,
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (action) async {
                  if (action == 'rename') {
                    await _showRenameGroupDialog(context, ref, detail);
                  } else if (action == 'delete') {
                    await _confirmDeleteGroup(context, ref, detail);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('重新命名群組')),
                  PopupMenuItem(value: 'delete', child: Text('刪除群組')),
                ],
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () async {
              bumpLedgerRevision(ref);
              await ref.read(groupDetailProvider(groupId).future);
              await ref.read(groupSettlementsProvider(groupId).future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                _MembersCard(detail: detail),
                const SizedBox(height: 12),
                settlementsAsync.when(
                  data: (overview) => _SettlementPlanCard(
                    detail: detail,
                    overview: overview,
                  ),
                  loading: () => const Card(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ),
                  error: (err, _) => Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('載入結算計畫失敗：$err'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _ExpensesListCard(detail: detail),
                const SizedBox(height: 12),
                settlementsAsync.when(
                  data: (overview) => overview.records.isEmpty
                      ? const SizedBox.shrink()
                      : _SettlementRecordsCard(
                          groupId: detail.id,
                          overview: overview,
                        ),
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            heroTag: 'fab_add_group_expense_${detail.id}',
            onPressed: () => _openExpenseSheet(context, detail),
            icon: const Icon(Icons.add_rounded),
            label: const Text('新增分帳'),
          ),
        );
      },
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('分帳群組')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('分帳群組')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('載入群組失敗：$err'),
        ),
      ),
    );
  }

  Future<void> _openExpenseSheet(
    BuildContext context,
    SplitGroupDetail detail, {
    GroupExpenseView? existing,
  }) async {
    await showGroupExpenseSheet(
      context,
      detail: detail,
      existingExpense: existing,
    );
  }

  Future<void> _showRenameGroupDialog(
    BuildContext context,
    WidgetRef ref,
    SplitGroupDetail detail,
  ) async {
    final res = await showTextPromptDialog(
      context,
      title: '重新命名群組',
      initialValue: detail.name,
      labelText: '群組名稱',
    );
    if (res != null) {
      try {
        await ref
            .read(groupsServiceProvider)
            .renameGroup(detail.id, name: res.text);
        await notifyGroupMutated(ref, detail.id);
      } on DomainError catch (exc) {
        if (context.mounted) {
          showAppSnackBar(context, exc.message, isError: true);
        }
      }
    }
  }

  Future<void> _confirmDeleteGroup(
    BuildContext context,
    WidgetRef ref,
    SplitGroupDetail detail,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('刪除分帳群組？'),
        content: Text(
          '確定要刪除「${detail.name}」嗎？這會連同刪除所有群組消費、結算紀錄以及同步到個人記帳的「[分帳]」支出。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('確認刪除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        try {
          await ref.read(shareSyncServiceProvider).revokeGroupShare(detail.id);
        } on Object {
          // Best-effort cleanup of cloud share when deleting group.
        }
        await ref.read(groupsServiceProvider).deleteGroup(detail.id);
        bumpLedgerRevision(ref);
        if (context.mounted) {
          Navigator.of(context).pop();
          showAppSnackBar(context, '已刪除分帳群組「${detail.name}」');
        }
      } on DomainError catch (exc) {
        if (context.mounted) {
          showAppSnackBar(context, exc.message, isError: true);
        }
      }
    }
  }
}

class _MembersCard extends ConsumerWidget {
  const _MembersCard({required this.detail});

  final SplitGroupDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    '群組成員 (${detail.members.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: () => _addFromContacts(context, ref),
                        icon: const Icon(Icons.contacts_outlined, size: 16),
                        label: const Text('聯絡人'),
                      ),
                      TextButton.icon(
                        onPressed: () => _showAddMemberDialog(context, ref),
                        icon: const Icon(Icons.person_add_outlined, size: 16),
                        label: const Text('手動新增'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final member in detail.members)
                  ActionChip(
                    avatar: member.isSelf
                        ? const Icon(Icons.person_rounded, size: 16)
                        : null,
                    label: Text(
                      member.isSelf ? '${member.name} (我)' : member.name,
                    ),
                    onPressed: () =>
                        _showMemberActionsDialog(context, ref, member),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addFromContacts(BuildContext context, WidgetRef ref) async {
    try {
      final name =
          await ref.read(localPlatformActionsProvider).pickContactName();
      if (!context.mounted || name == null) {
        return;
      }
      await ref.read(groupsServiceProvider).addMember(detail.id, name: name);
      await notifyGroupMutated(ref, detail.id);
      if (context.mounted) {
        showAppSnackBar(context, '已加入成員「$name」');
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }

  Future<void> _showAddMemberDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final res = await showTextPromptDialog(
      context,
      title: '新增群組成員',
      labelText: '成員名稱',
      confirmLabel: '加入',
    );
    if (res != null) {
      try {
        await ref
            .read(groupsServiceProvider)
            .addMember(detail.id, name: res.text);
        await notifyGroupMutated(ref, detail.id);
      } on DomainError catch (exc) {
        if (context.mounted) {
          showAppSnackBar(context, exc.message, isError: true);
        }
      }
    }
  }

  Future<void> _showMemberActionsDialog(
    BuildContext context,
    WidgetRef ref,
    GroupMemberView member,
  ) async {
    final res = await showTextPromptDialog(
      context,
      title: member.isSelf ? '編輯「我」的稱呼' : '管理成員「${member.name}」',
      initialValue: member.name,
      labelText: '成員名稱',
      autofocus: false,
      confirmLabel: '儲存名稱',
      confirmAction: 'rename',
      extraActionLabel: !member.isSelf ? '移除成員' : null,
      extraActionValue: !member.isSelf ? 'delete' : null,
    );
    if (res == null) {
      return;
    }
    try {
      if (res.action == 'rename') {
        await ref.read(groupsServiceProvider).renameMember(
              detail.id,
              member.id,
              name: res.text,
            );
        await notifyGroupMutated(ref, detail.id);
      } else if (res.action == 'delete') {
        await ref
            .read(groupsServiceProvider)
            .deleteMember(detail.id, member.id);
        await notifyGroupMutated(ref, detail.id);
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }
}

class _SettlementPlanCard extends ConsumerWidget {
  const _SettlementPlanCard({
    required this.detail,
    required this.overview,
  });

  final SplitGroupDetail detail;
  final GroupSettlementOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text(
                    '淨餘額與最少轉帳結算',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '結算幣別 ${overview.currency} · 總計 ${formatMoney(overview.totalSpent, currency: overview.currency)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            for (final bal in overview.balances)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        bal.isSelf
                            ? '${bal.memberName} (我)'
                            : bal.memberName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      bal.netBalance > zeroMoney
                          ? '應收 ${formatMoney(bal.netBalance, currency: overview.currency)}'
                          : (bal.netBalance < zeroMoney
                              ? '應付 ${formatMoney(bal.netBalance.abs(), currency: overview.currency)}'
                              : '已結清'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: bal.netBalance > zeroMoney
                            ? BentoColors.incomeColor(brightness)
                            : (bal.netBalance < zeroMoney
                                ? BentoColors.expenseColor(brightness)
                                : colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 22),
            if (overview.suggestedTransfers.isEmpty)
              const Text(
                '目前所有成員帳目已結清！',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              )
            else ...[
              const Text(
                '建議最少轉帳',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              for (final tr in overview.suggestedTransfers)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${tr.fromMemberName} → ${tr.toMemberName} · ${formatMoney(tr.amount, currency: overview.currency)}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      FilledButton.tonal(
                        onPressed: () =>
                            _markSuggestedTransferPaid(context, ref, tr),
                        child: const Text('記為已還款'),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: overview.summaryText),
                    );
                    if (context.mounted) {
                      showAppSnackBar(context, '已複製結算文字到剪貼簿');
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('複製結算文字'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await ref.read(localPlatformActionsProvider).shareText(
                            text: overview.summaryText,
                            subject: '【${detail.name}】分帳結算',
                          );
                    } on DomainError catch (exc) {
                      if (context.mounted) {
                        showAppSnackBar(context, exc.message, isError: true);
                      }
                    }
                  },
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('分享結算'),
                ),
                if (detail.members.length >= 2)
                  TextButton.icon(
                    onPressed: () =>
                        _showManualSettlementDialog(context, ref, detail),
                    icon: const Icon(Icons.payments_outlined, size: 16),
                    label: const Text('手動登記還款'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _markSuggestedTransferPaid(
    BuildContext context,
    WidgetRef ref,
    SuggestedTransfer tr,
  ) async {
    try {
      await ref.read(settlementsServiceProvider).createSettlementRecord(
            detail.id,
            fromMemberId: tr.fromMemberId,
            toMemberId: tr.toMemberId,
            amount: tr.amount,
            note: '依結算建議還款',
          );
      await notifyGroupMutated(ref, detail.id);
      if (context.mounted) {
        showAppSnackBar(
          context,
          '已記錄 ${tr.fromMemberName} → ${tr.toMemberName} ${formatMoney(tr.amount, currency: detail.currency)}',
        );
      }
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }

  Future<void> _showManualSettlementDialog(
    BuildContext context,
    WidgetRef ref,
    SplitGroupDetail detail,
  ) async {
    final result =
        await showDialog<({int fromId, int toId, String amount, String note})>(
      context: context,
      builder: (_) => _ManualSettlementDialog(detail: detail),
    );
    if (result == null) {
      return;
    }
    try {
      final parsedAmt = quantizeMoney(result.amount);
      await ref.read(settlementsServiceProvider).createSettlementRecord(
            detail.id,
            fromMemberId: result.fromId,
            toMemberId: result.toId,
            amount: parsedAmt,
            note: result.note,
          );
      await notifyGroupMutated(ref, detail.id);
    } on DomainError catch (exc) {
      if (context.mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } on Object {
      if (context.mounted) {
        showAppSnackBar(context, '請輸入有效的正數還款金額。', isError: true);
      }
    }
  }
}

class _ManualSettlementDialog extends StatefulWidget {
  const _ManualSettlementDialog({required this.detail});

  final SplitGroupDetail detail;

  @override
  State<_ManualSettlementDialog> createState() =>
      _ManualSettlementDialogState();
}

class _ManualSettlementDialogState extends State<_ManualSettlementDialog> {
  late int _fromId = widget.detail.members.last.id;
  late int _toId = widget.detail.members.first.id;
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手動登記還款'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<int>(
            key: ValueKey('set_from_$_fromId'),
            initialValue: _fromId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '付款成員'),
            items: [
              for (final m in widget.detail.members)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(
                    m.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _fromId = v);
            },
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<int>(
            key: ValueKey('set_to_$_toId'),
            initialValue: _toId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '收款成員'),
            items: [
              for (final m in widget.detail.members)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(
                    m.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _toId = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration:
                InputDecoration(labelText: '金額 (${widget.detail.currency})'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _noteController,
            decoration: const InputDecoration(labelText: '備註（選填）'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            fromId: _fromId,
            toId: _toId,
            amount: _amountController.text,
            note: _noteController.text,
          )),
          child: const Text('確認'),
        ),
      ],
    );
  }
}

class _ExpensesListCard extends ConsumerWidget {
  const _ExpensesListCard({required this.detail});

  final SplitGroupDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '群組消費明細 (${detail.expenses.length})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            if (detail.expenses.isEmpty)
              Text(
                '尚未新增群組消費，點擊右下角「新增分帳」開始記錄！',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final exp in detail.expenses)
                () {
                  final isForeign = exp.currency != detail.currency;
                  final splitDetails = isForeign
                      ? exp.splits
                          .map((s) {
                            final basePart =
                                '${s.memberName} ${formatMoney(s.shareAmount, currency: detail.currency)}';
                            if (s.originalShareAmount != null) {
                              return '$basePart (${formatMoney(s.originalShareAmount!, currency: exp.currency)})';
                            }
                            return basePart;
                          })
                          .join(' · ')
                      : null;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            exp.description,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (isForeign) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${exp.currency} → ${detail.currency}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      '${IsoDateTextConverter.formatIsoDate(exp.occurredOn)} · ${exp.payerName} 先付 · ${exp.splitMode.labelZh}'
                      '${isForeign ? ' · @ ${formatRateString(exp.fxRate)}' : ''}'
                      '${exp.syncedTransactionId != null ? ' · 已同步個人帳本' : ''}'
                      '${splitDetails != null ? '\n$splitDetails' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          formatMoney(exp.totalAmount, currency: exp.currency),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (isForeign)
                          Text(
                            '≈ ${formatMoney(exp.groupAmount, currency: detail.currency)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.primary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                    onTap: () async {
                      await showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => _GroupExpenseSheet(
                          detail: detail,
                          existingExpense: exp,
                        ),
                      );
                    },
                  );
                }(),
          ],
        ),
      ),
    );
  }
}

class _SettlementRecordsCard extends ConsumerWidget {
  const _SettlementRecordsCard({
    required this.groupId,
    required this.overview,
  });

  final int groupId;
  final GroupSettlementOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '已登記還款紀錄 (${overview.records.length})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            for (final rec in overview.records)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${rec.fromMemberName} → ${rec.toMemberName} · ${formatMoney(rec.amount, currency: rec.currency)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '${IsoDateTextConverter.formatIsoDate(rec.settledOn)}'
                  '${rec.note.isNotEmpty ? ' · ${rec.note}' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: IconButton(
                  tooltip: '撤銷此還款紀錄',
                  onPressed: () async {
                    try {
                      await ref
                          .read(settlementsServiceProvider)
                          .deleteSettlementRecord(groupId, rec.id);
                      await notifyGroupMutated(ref, groupId);
                      if (context.mounted) {
                        showAppSnackBar(context, '已撤銷還款紀錄');
                      }
                    } on DomainError catch (exc) {
                      if (context.mounted) {
                        showAppSnackBar(context, exc.message, isError: true);
                      }
                    }
                  },
                  icon: const Icon(Icons.undo_rounded, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> showGroupExpenseSheet(
  BuildContext context, {
  required SplitGroupDetail detail,
  GroupExpenseView? existingExpense,
  String? prefillDescription,
  Decimal? prefillAmount,
  String? prefillCurrency,
  DateTime? prefillOccurredOn,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _GroupExpenseSheet(
      detail: detail,
      existingExpense: existingExpense,
      prefillDescription: prefillDescription,
      prefillAmount: prefillAmount,
      prefillCurrency: prefillCurrency,
      prefillOccurredOn: prefillOccurredOn,
    ),
  );
}

class _GroupExpenseSheet extends ConsumerStatefulWidget {
  const _GroupExpenseSheet({
    required this.detail,
    this.existingExpense,
    this.prefillDescription,
    this.prefillAmount,
    this.prefillCurrency,
    this.prefillOccurredOn,
  });

  final SplitGroupDetail detail;
  final GroupExpenseView? existingExpense;
  final String? prefillDescription;
  final Decimal? prefillAmount;
  final String? prefillCurrency;
  final DateTime? prefillOccurredOn;

  @override
  ConsumerState<_GroupExpenseSheet> createState() => _GroupExpenseSheetState();
}

class _GroupExpenseSheetState extends ConsumerState<_GroupExpenseSheet> {
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _overrideGroupAmountController =
      TextEditingController();
  final TextEditingController _overrideFxRateController =
      TextEditingController();
  final Map<int, TextEditingController> _memberValueControllers = {};

  late int _payerMemberId;
  late String _currency;
  late SplitMode _splitMode;
  late RoundingMode _roundingMode;
  late DateTime _occurredOn;
  late Set<int> _selectedMemberIds;
  late bool _syncPersonalShare;
  int? _personalAccountId;
  int? _personalCategoryId;
  Decimal? _autoResolvedRate;
  bool _showFxOverride = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingExpense;
    final members = widget.detail.members;
    if (existing != null) {
      _descController.text = existing.description;
      _amountController.text = formatMoneyString(existing.totalAmount);
      _payerMemberId = existing.payerMemberId;
      _currency = existing.currency;
      _splitMode = existing.splitMode;
      _roundingMode = existing.roundingMode;
      _occurredOn = existing.occurredOn;
      _selectedMemberIds = {for (final s in existing.splits) s.memberId};
      _syncPersonalShare = existing.syncedTransactionId != null;
      _personalAccountId = existing.syncedAccountId;
      _personalCategoryId = existing.syncedCategoryId;
      if (existing.currency != widget.detail.currency) {
        _autoResolvedRate = existing.fxRate;
      }
      for (final m in members) {
        final match = existing.splits
            .where((s) => s.memberId == m.id)
            .firstOrNull;
        final initialVal = existing.splitMode == SplitMode.exact
            ? (match != null
                ? formatMoneyString(
                    match.originalShareAmount ?? match.shareAmount,
                  )
                : '')
            : (existing.splitMode == SplitMode.shares
                ? (match?.shareWeight != null
                    ? formatMoneyString(match!.shareWeight!)
                    : '1')
                : '1');
        _memberValueControllers[m.id] =
            TextEditingController(text: initialVal);
      }
    } else {
      if (widget.prefillDescription != null &&
          widget.prefillDescription!.trim().isNotEmpty) {
        _descController.text = widget.prefillDescription!.trim();
      }
      if (widget.prefillAmount != null) {
        _amountController.text = formatMoneyString(widget.prefillAmount!);
      }
      _payerMemberId = members.first.id;
      final prefillCur = widget.prefillCurrency?.trim().toUpperCase();
      _currency = (prefillCur != null &&
              supportedCurrencyCodes.contains(prefillCur))
          ? prefillCur
          : (widget.detail.expenses.isNotEmpty
              ? widget.detail.expenses.first.currency
              : widget.detail.currency);
      _splitMode = SplitMode.equal;
      _roundingMode = RoundingMode.integer;
      final prefillDate = widget.prefillOccurredOn;
      if (prefillDate != null) {
        _occurredOn = DateTime(
          prefillDate.year,
          prefillDate.month,
          prefillDate.day,
        );
      } else {
        final now = DateTime.now();
        _occurredOn = DateTime(now.year, now.month, now.day);
      }
      _selectedMemberIds = {for (final m in members) m.id};
      _syncPersonalShare = false;
      for (final m in members) {
        _memberValueControllers[m.id] = TextEditingController(text: '1');
      }
    }

    if (_currency != widget.detail.currency) {
      Future.microtask(_loadAutoRate);
    }
  }

  Future<void> _loadAutoRate() async {
    final cur = _currency;
    if (cur == widget.detail.currency) {
      if (mounted) {
        setState(() => _autoResolvedRate = oneRate);
      }
      return;
    }
    try {
      final rate = await ref.read(fxServiceProvider).resolveRate(
            fromCurrency: cur,
            toCurrency: widget.detail.currency,
            asOfDate: _occurredOn,
          );
      if (mounted && _currency == cur) {
        setState(() => _autoResolvedRate = rate);
      }
    } on DomainError {
      if (mounted && _currency == cur) {
        setState(() => _autoResolvedRate = null);
      }
    }
  }

  @override
  void dispose() {
    _descController.dispose();
    _amountController.dispose();
    _overrideGroupAmountController.dispose();
    _overrideFxRateController.dispose();
    for (final ctrl in _memberValueControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Decimal? _tryParsePositiveMoney(String raw) {
    final cleaned = raw.trim().replaceAll(',', '');
    if (cleaned.isEmpty) {
      return null;
    }
    try {
      final parsed = quantizeMoney(cleaned);
      return parsed > zeroMoney ? parsed : null;
    } on Object {
      return null;
    }
  }

  Decimal? _tryParsePositiveRate(String raw) {
    final cleaned = raw.trim().replaceAll(',', '');
    if (cleaned.isEmpty) {
      return null;
    }
    try {
      return quantizeRate(cleaned);
    } on Object {
      return null;
    }
  }

  Widget _buildFxPreviewBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final existing = widget.existingExpense;
    final parsedAmt = _tryParsePositiveMoney(_amountController.text);
    final overrideGrp =
        _tryParsePositiveMoney(_overrideGroupAmountController.text);
    final overrideRate = _tryParsePositiveRate(_overrideFxRateController.text);
    final Decimal? activeRate = overrideRate ??
        ((existing != null && existing.currency == _currency)
            ? existing.fxRate
            : _autoResolvedRate);

    final String message;
    if (parsedAmt != null && overrideGrp != null) {
      message =
          '實付換算：${formatMoney(parsedAmt, currency: _currency)} → ${formatMoney(overrideGrp, currency: widget.detail.currency)}（銀行實付覆寫）';
    } else if (parsedAmt != null && activeRate != null) {
      final preview = convertAmount(parsedAmt, activeRate);
      message =
          '預估換算：${formatMoney(parsedAmt, currency: _currency)} ≈ ${formatMoney(preview, currency: widget.detail.currency)}（1 $_currency = ${formatRateString(activeRate)} ${widget.detail.currency}）';
    } else if (activeRate != null) {
      message =
          '參考匯率：1 $_currency = ${formatRateString(activeRate)} ${widget.detail.currency}';
    } else {
      message = '找不到 $_currency 匯率快照，請手動填寫實付金額或匯率';
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.currency_exchange_rounded,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: () => setState(() => _showFxOverride = !_showFxOverride),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                _showFxOverride ? '收合匯率／實付調整' : '手動調整實際入帳金額 / 匯率',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ),
          if (_showFxOverride) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _overrideGroupAmountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: '實付 ${widget.detail.currency} 金額（優先）',
                      hintText: existing != null
                          ? '目前 ${formatMoneyString(existing.groupAmount)}'
                          : '銀行實際扣款',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _overrideFxRateController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: '自訂匯率',
                      hintText: activeRate != null
                          ? formatRateString(activeRate)
                          : '0.052000',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _submit(
    List<AccountSummary> accounts,
    List<Category> expenseCats,
  ) async {
    if (_saving) {
      return;
    }
    final Decimal totalAmount;
    try {
      totalAmount = quantizeMoney(_amountController.text);
    } on Object {
      showAppSnackBar(context, '請輸入有效的正數消費總金額。', isError: true);
      return;
    }

    final splits = <SplitInput>[];
    for (final m in widget.detail.members) {
      if (!_selectedMemberIds.contains(m.id)) {
        continue;
      }
      final rawVal = _memberValueControllers[m.id]!.text.trim();
      if (_splitMode == SplitMode.equal) {
        splits.add(SplitInput(memberId: m.id));
      } else if (_splitMode == SplitMode.exact) {
        try {
          splits.add(
            SplitInput(memberId: m.id, exactAmount: quantizeMoney(rawVal)),
          );
        } on Object {
          showAppSnackBar(context, '請為 ${m.name} 輸入有效金額。', isError: true);
          return;
        }
      } else {
        try {
          final shares = Decimal.parse(rawVal);
          splits.add(SplitInput(memberId: m.id, shares: shares));
        } on Object {
          showAppSnackBar(context, '請為 ${m.name} 輸入有效份數。', isError: true);
          return;
        }
      }
    }

    final effAccId = _personalAccountId ??
        (accounts.isNotEmpty ? accounts.first.id : null);
    final effCatId = _personalCategoryId ??
        (expenseCats.isNotEmpty ? expenseCats.first.id : null);

    Decimal? parsedGroupAmount;
    Decimal? parsedFxRate;
    if (_currency != widget.detail.currency) {
      final rawGrp = _overrideGroupAmountController.text.trim();
      if (rawGrp.isNotEmpty) {
        final val = _tryParsePositiveMoney(rawGrp);
        if (val == null) {
          showAppSnackBar(context, '實付群組金額必須為大於 0 的有效數值。', isError: true);
          return;
        }
        parsedGroupAmount = val;
      }
      final rawRate = _overrideFxRateController.text.trim();
      if (rawRate.isNotEmpty) {
        final val = _tryParsePositiveRate(rawRate);
        if (val == null) {
          showAppSnackBar(context, '自訂匯率必須為大於 0 的有效數值。', isError: true);
          return;
        }
        parsedFxRate = val;
      }
    }

    setState(() => _saving = true);
    try {
      final baseCurrency = ref.read(defaultCurrencyProvider);
      final service = ref.read(groupsServiceProvider);
      if (widget.existingExpense == null) {
        await service.createGroupExpense(
          widget.detail.id,
          payerMemberId: _payerMemberId,
          description: _descController.text,
          totalAmount: totalAmount,
          currency: _currency,
          fxRate: parsedFxRate,
          groupAmount: parsedGroupAmount,
          splitMode: _splitMode,
          roundingMode: _roundingMode,
          splits: splits,
          occurredOn: _occurredOn,
          syncPersonalShare: _syncPersonalShare,
          personalAccountId: _syncPersonalShare ? effAccId : null,
          personalCategoryId: _syncPersonalShare ? effCatId : null,
          baseCurrency: baseCurrency,
        );
      } else {
        await service.updateGroupExpense(
          widget.detail.id,
          widget.existingExpense!.id,
          payerMemberId: _payerMemberId,
          description: _descController.text,
          totalAmount: totalAmount,
          currency: _currency,
          fxRate: parsedFxRate,
          groupAmount: parsedGroupAmount,
          splitMode: _splitMode,
          roundingMode: _roundingMode,
          splits: splits,
          occurredOn: _occurredOn,
          syncPersonalShare: _syncPersonalShare,
          personalAccountId: _syncPersonalShare ? effAccId : null,
          personalCategoryId: _syncPersonalShare ? effCatId : null,
          baseCurrency: baseCurrency,
        );
      }
      await notifyGroupMutated(ref, widget.detail.id);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _deleteExpense() async {
    final existing = widget.existingExpense;
    if (existing == null || _saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(groupsServiceProvider)
          .deleteGroupExpense(widget.detail.id, existing.id);
      await notifyGroupMutated(ref, widget.detail.id);
      if (mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, '已刪除群組消費「${existing.description}」');
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final accountsAsync = ref.watch(activeAccountsProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: accountsAsync.when(
          data: (accounts) => categoriesAsync.when(
            data: (allCats) {
              final expenseCats = allCats
                  .where((c) => c.categoryType == CategoryType.expense.value)
                  .toList(growable: false);
              final effAccId =
                  accounts.any((a) => a.id == _personalAccountId)
                      ? _personalAccountId
                      : (accounts.isNotEmpty ? accounts.first.id : null);
              final effCatId =
                  expenseCats.any((c) => c.id == _personalCategoryId)
                      ? _personalCategoryId
                      : (expenseCats.isNotEmpty ? expenseCats.first.id : null);

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        widget.existingExpense == null ? '新增群組消費' : '編輯群組消費',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (widget.existingExpense != null)
                        IconButton(
                          tooltip: '刪除消費',
                          onPressed: _saving ? null : _deleteExpense,
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _descController,
                    decoration: const InputDecoration(
                      labelText: '消費說明',
                      hintText: '例如：海鮮晚餐、的士車資',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SizedBox(
                        width: 112,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('exp_cur_$_currency'),
                          initialValue: supportedCurrencyCodes.contains(_currency)
                              ? _currency
                              : widget.detail.currency,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '消費幣別'),
                          items: [
                            for (final (code, _) in supportedCurrencies)
                              DropdownMenuItem(
                                value: code,
                                child: Text(
                                  code,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v == null || v == _currency) {
                              return;
                            }
                            setState(() {
                              _currency = v;
                              if (_currency == widget.detail.currency) {
                                _overrideGroupAmountController.clear();
                                _overrideFxRateController.clear();
                                _showFxOverride = false;
                                _autoResolvedRate = oneRate;
                              } else {
                                _autoResolvedRate = null;
                              }
                            });
                            if (_currency != widget.detail.currency) {
                              _loadAutoRate();
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _amountController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: '總金額 ($_currency)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_currency != widget.detail.currency) ...[
                    const SizedBox(height: 10),
                    _buildFxPreviewBanner(context),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    key: ValueKey('exp_payer_$_payerMemberId'),
                    initialValue: _payerMemberId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '誰先付款'),
                    items: [
                      for (final m in widget.detail.members)
                        DropdownMenuItem(
                          value: m.id,
                          child: Text(
                            m.name,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _payerMemberId = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<SplitMode>(
                    segments: const [
                      ButtonSegment(value: SplitMode.equal, label: Text('均分')),
                      ButtonSegment(value: SplitMode.exact, label: Text('指定金額')),
                      ButtonSegment(value: SplitMode.shares, label: Text('份數')),
                    ],
                    selected: {_splitMode},
                    onSelectionChanged: (sel) {
                      setState(() => _splitMode = sel.first);
                    },
                  ),
                  if (_splitMode != SplitMode.exact) ...[
                    const SizedBox(height: 10),
                    SegmentedButton<RoundingMode>(
                      segments: const [
                        ButtonSegment(
                          value: RoundingMode.integer,
                          label: Text(
                            '整數（吸收餘數）',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        ButtonSegment(
                          value: RoundingMode.exactCent,
                          label: Text(
                            '精確至 0.01',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                      selected: {_roundingMode},
                      onSelectionChanged: (sel) {
                        setState(() => _roundingMode = sel.first);
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    '參與分攤成員',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  for (final m in widget.detail.members)
                    Row(
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: _selectedMemberIds.contains(m.id),
                            onChanged: (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedMemberIds.add(m.id);
                                } else {
                                  _selectedMemberIds.remove(m.id);
                                }
                              });
                            },
                            title: Text(
                              m.isSelf ? '${m.name} (我)' : m.name,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                        if (_splitMode != SplitMode.equal &&
                            _selectedMemberIds.contains(m.id))
                          SizedBox(
                            width: 100,
                            child: TextField(
                              controller: _memberValueControllers[m.id],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: _splitMode == SplitMode.exact
                                    ? '金額'
                                    : '份數',
                              ),
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _occurredOn,
                        firstDate: DateTime(2000, 1, 1),
                        lastDate: DateTime(2100, 12, 31),
                      );
                      if (picked != null && mounted) {
                        setState(() => _occurredOn = picked);
                        if (_currency != widget.detail.currency) {
                          await _loadAutoRate();
                        }
                      }
                    },
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(IsoDateTextConverter.formatIsoDate(_occurredOn)),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '同步我的份額到個人記帳',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      '自動以「[分帳]」記錄我本人應付的金額',
                      style: TextStyle(fontSize: 11),
                    ),
                    value: _syncPersonalShare,
                    onChanged: (v) => setState(() => _syncPersonalShare = v),
                  ),
                  if (_syncPersonalShare &&
                      accounts.isNotEmpty &&
                      expenseCats.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('sync_acc_$effAccId'),
                            initialValue: effAccId,
                            isExpanded: true,
                            decoration:
                                const InputDecoration(labelText: '扣款帳戶'),
                            items: [
                              for (final a in accounts)
                                DropdownMenuItem(
                                  value: a.id,
                                  child: Text(
                                    a.name,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => _personalAccountId = v),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('sync_cat_$effCatId'),
                            initialValue: effCatId,
                            isExpanded: true,
                            decoration:
                                const InputDecoration(labelText: '支出分類'),
                            items: [
                              for (final c in expenseCats)
                                DropdownMenuItem(
                                  value: c.id,
                                  child: Text(
                                    c.name,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => _personalCategoryId = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed:
                        _saving ? null : () => _submit(accounts, expenseCats),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(_saving ? '儲存中...' : '儲存群組消費'),
                  ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text('載入分類失敗：$e'),
          ),
          loading: () => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text('載入帳戶失敗：$e'),
        ),
      ),
    );
  }
}
