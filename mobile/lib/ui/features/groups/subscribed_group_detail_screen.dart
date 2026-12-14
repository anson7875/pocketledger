import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../domain/shared_group.dart';
import '../../../providers/app_providers.dart';
import '../../../services/share_sync_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';

class SubscribedGroupDetailScreen extends ConsumerWidget {
  const SubscribedGroupDetailScreen({super.key, required this.subscriptionId});

  final int subscriptionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(subscribedGroupDetailProvider(subscriptionId));

    return detailAsync.when(
      data: (detail) => Scaffold(
        appBar: AppBar(
          title: Text(
            detail.summary.groupName,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          actions: [
            IconButton(
              tooltip: '取消訂閱',
              onPressed: () => _confirmUnsubscribe(context, ref, detail.summary),
              icon: const Icon(Icons.link_off_rounded, size: 20),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: () async {
            try {
              await ref
                  .read(shareSyncServiceProvider)
                  .refreshSubscription(subscriptionId);
              bumpLedgerRevision(ref);
            } on DomainError catch (exc) {
              if (context.mounted) {
                showAppSnackBar(context, exc.message, isError: true);
              }
            }
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              _SubscribedHeroCard(detail: detail),
              const SizedBox(height: 12),
              _ClaimAndSyncCard(detail: detail),
              const SizedBox(height: 12),
              _SubscribedSettlementCard(detail: detail),
              const SizedBox(height: 12),
              _SubscribedExpensesCard(snapshot: detail.snapshot),
              if (detail.snapshot.settlements.isNotEmpty) ...[
                const SizedBox(height: 12),
                _SubscribedSettlementsHistoryCard(snapshot: detail.snapshot),
              ],
            ],
          ),
        ),
      ),
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('唯讀共享群組')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('唯讀共享群組')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('載入唯讀群組失敗：$err'),
        ),
      ),
    );
  }

  Future<void> _confirmUnsubscribe(
    BuildContext context,
    WidgetRef ref,
    SubscribedSharedGroupSummary summary,
  ) async {
    var deleteSynced = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('取消訂閱此唯讀群組？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('確定要移除「${summary.groupName}」的唯讀訂閱嗎？'),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteSynced,
                onChanged: (v) => setDlgState(() => deleteSynced = v ?? false),
                title: const Text(
                  '同時刪除已同步到我帳本的「[分帳]」支出',
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dlgCtx).pop(true),
              child: const Text('確定移除'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await ref.read(shareSyncServiceProvider).unsubscribe(
            subscriptionId,
            deleteSyncedTransactions: deleteSynced,
          );
      bumpLedgerRevision(ref);
      if (context.mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, '已移除「${summary.groupName}」唯讀訂閱');
      }
    }
  }
}

class _SubscribedHeroCard extends StatelessWidget {
  const _SubscribedHeroCard({required this.detail});

  final SubscribedSharedGroupDetail detail;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final summary = detail.summary;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: brightness == Brightness.dark
              ? BentoColors.heroGradientDark
              : BentoColors.heroGradientLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '唯讀加密同步 · 群主維護',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'v${summary.remoteVersion}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatMoney(summary.totalSpent, currency: summary.currency),
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '下拉可取得群主最新加密帳目（${summary.memberCount} 位成員 · ${summary.expenseCount} 筆消費）',
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClaimAndSyncCard extends ConsumerWidget {
  const _ClaimAndSyncCard({required this.detail});

  final SubscribedSharedGroupDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = detail.summary;
    final members = detail.snapshot.members;
    final accountsAsync = ref.watch(activeAccountsProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);

    final effectiveClaimId =
        members.any((m) => m.id == summary.claimedMemberId)
            ? summary.claimedMemberId
            : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '認領身份與個人帳本同步',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int?>(
              key: ValueKey('sub_claim_$effectiveClaimId'),
              initialValue: effectiveClaimId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '我是這個群組裡的誰？'),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text(
                    '尚未認領（僅查看總覽）',
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                for (final m in members)
                  DropdownMenuItem<int?>(
                    value: m.id,
                    child: Text(
                      m.isHost ? '${m.name}（群主）' : m.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
              ],
              onChanged: (val) async {
                await ref.read(shareSyncServiceProvider).updateSubscriptionSettings(
                      summary.id,
                      claimedMemberId: val,
                      clearClaimedMember: val == null,
                      baseCurrency: ref.read(defaultCurrencyProvider),
                    );
                bumpLedgerRevision(ref);
              },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '自動同步我的份額到個人帳本',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                '群主新增、修改或刪除消費時，依每筆 UUID 自動對齊我的「[分帳]」支出（不重複入帳）',
                style: TextStyle(fontSize: 11),
              ),
              value: summary.autoSyncPersonalShare,
              onChanged: effectiveClaimId == null
                  ? null
                  : (enabled) async {
                      await ref
                          .read(shareSyncServiceProvider)
                          .updateSubscriptionSettings(
                            summary.id,
                            autoSyncPersonalShare: enabled,
                            baseCurrency: ref.read(defaultCurrencyProvider),
                          );
                      bumpLedgerRevision(ref);
                      if (context.mounted && enabled) {
                        showAppSnackBar(context, '已將你的分攤份額同步至個人帳本');
                      }
                    },
            ),
            if (summary.autoSyncPersonalShare && effectiveClaimId != null)
              accountsAsync.when(
                data: (accounts) => categoriesAsync.when(
                  data: (cats) {
                    final expenseCats = cats
                        .where((c) => c.categoryType == 'expense')
                        .toList(growable: false);
                    final effAccId = accounts.any(
                      (a) => a.id == summary.personalAccountId,
                    )
                        ? summary.personalAccountId
                        : (accounts.isNotEmpty ? accounts.first.id : null);
                    final effCatId = expenseCats.any(
                      (c) => c.id == summary.personalCategoryId,
                    )
                        ? summary.personalCategoryId
                        : (expenseCats.isNotEmpty ? expenseCats.first.id : null);

                    if (accounts.isEmpty || expenseCats.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('sub_acc_$effAccId'),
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
                            onChanged: (v) async {
                              if (v == null) return;
                              await ref
                                  .read(shareSyncServiceProvider)
                                  .updateSubscriptionSettings(
                                    summary.id,
                                    personalAccountId: v,
                                    baseCurrency:
                                        ref.read(defaultCurrencyProvider),
                                  );
                              bumpLedgerRevision(ref);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('sub_cat_$effCatId'),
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
                            onChanged: (v) async {
                              if (v == null) return;
                              await ref
                                  .read(shareSyncServiceProvider)
                                  .updateSubscriptionSettings(
                                    summary.id,
                                    personalCategoryId: v,
                                    baseCurrency:
                                        ref.read(defaultCurrencyProvider),
                                  );
                              bumpLedgerRevision(ref);
                            },
                          ),
                        ),
                      ],
                    );
                  },
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                ),
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}

class _SubscribedSettlementCard extends StatelessWidget {
  const _SubscribedSettlementCard({required this.detail});

  final SubscribedSharedGroupDetail detail;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final claimedId = detail.summary.claimedMemberId;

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
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: detail.summaryText),
                      );
                      if (context.mounted) {
                        showAppSnackBar(context, '已複製結算文字');
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('複製明細'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            for (final bal in detail.balances)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: EdgeInsets.symmetric(
                  horizontal: bal.memberId == claimedId ? 8 : 0,
                  vertical: 5,
                ),
                decoration: bal.memberId == claimedId
                    ? BoxDecoration(
                        color: BentoColors.incomeColor(brightness)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      )
                    : null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        bal.memberId == claimedId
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
                          ? '應收 ${formatMoney(bal.netBalance, currency: detail.summary.currency)}'
                          : (bal.netBalance < zeroMoney
                              ? '應付 ${formatMoney(bal.netBalance.abs(), currency: detail.summary.currency)}'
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
            const Divider(height: 20),
            if (detail.suggestedTransfers.isEmpty)
              Text(
                '目前所有成員已結清！',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final tr in detail.suggestedTransfers)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${tr.fromMemberName} → ${tr.toMemberName}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatMoney(
                          tr.amount,
                          currency: detail.summary.currency,
                        ),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _SubscribedExpensesCard extends StatelessWidget {
  const _SubscribedExpensesCard({required this.snapshot});

  final SharedGroupSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final memberNames = {
      for (final m in snapshot.members) m.id: m.name,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '群組消費明細 (${snapshot.expenses.length})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            if (snapshot.expenses.isEmpty)
              Text(
                '群主尚未新增群組消費。',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final exp in snapshot.expenses)
                () {
                  final isForeign = exp.isForeignCurrency(snapshot.currency);
                  final splitLine = exp.splits.map((s) {
                    final groupPart =
                        '${memberNames[s.memberId] ?? '成員'} ${formatMoney(s.shareAmount, currency: snapshot.currency)}';
                    if (isForeign && s.originalShareAmount != null) {
                      return '$groupPart (${formatMoney(s.originalShareAmount!, currency: exp.currency)})';
                    }
                    return groupPart;
                  }).join(' · ');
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
                              '${exp.currency} → ${snapshot.currency}',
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
                      '${IsoDateTextConverter.formatIsoDate(exp.occurredOn)} · ${memberNames[exp.payerMemberId] ?? '成員'} 先付 · ${exp.splitMode.labelZh}'
                      '${isForeign && exp.fxRate != null ? ' · @ ${formatRateString(exp.fxRate!)}' : ''}\n'
                      '$splitLine',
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
                          formatMoney(
                            exp.effectiveOriginalTotalAmount,
                            currency: exp.currency,
                          ),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (isForeign)
                          Text(
                            '≈ ${formatMoney(exp.effectiveGroupAmount, currency: snapshot.currency)}',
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
                  );
                }(),
          ],
        ),
      ),
    );
  }
}

class _SubscribedSettlementsHistoryCard extends StatelessWidget {
  const _SubscribedSettlementsHistoryCard({required this.snapshot});

  final SharedGroupSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final memberNames = {
      for (final m in snapshot.members) m.id: m.name,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '已登記還款紀錄 (${snapshot.settlements.length})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            for (final st in snapshot.settlements)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${memberNames[st.fromMemberId] ?? '成員'} → ${memberNames[st.toMemberId] ?? '成員'}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '${IsoDateTextConverter.formatIsoDate(st.settledOn)}${st.note.isNotEmpty ? ' · ${st.note}' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: Text(
                  formatMoney(st.amount, currency: st.currency),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
