import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountsAsync = ref.watch(accountsProvider);
    final showArchived = ref.watch(showArchivedAccountsProvider);

    return RefreshIndicator(
      onRefresh: () async {
        await triggerFxRefresh(ref, force: false);
        bumpLedgerRevision(ref);
        await ref.read(accountsProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _showAccountFormSheet(context, ref),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('新增帳戶'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => _showTransferSheet(context, ref),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('帳戶轉帳'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              const Text(
                '顯示已封存',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 6),
              Switch(
                value: showArchived,
                onChanged: (val) =>
                    ref.read(showArchivedAccountsProvider.notifier).state = val,
              ),
            ],
          ),
          const SizedBox(height: 6),
          accountsAsync.when(
            data: (accounts) {
              if (accounts.isEmpty) {
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('目前沒有符合條件的帳戶。')),
                  ),
                );
              }
              return Column(
                children: [
                  for (final account in accounts) ...[
                    _AccountCard(account: account),
                    const SizedBox(height: 10),
                  ],
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (err, _) => Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('載入帳戶失敗：$err'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAccountFormSheet(
    BuildContext context,
    WidgetRef ref, {
    AccountSummary? existing,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _AccountFormSheet(existing: existing),
    );
  }

  Future<void> _showTransferSheet(BuildContext context, WidgetRef ref) async {
    final active = await ref.read(activeAccountsProvider.future);
    if (!context.mounted) {
      return;
    }
    if (active.length < 2) {
      showAppSnackBar(context, '至少需要 2 個啟用中的帳戶才可轉帳。', isError: true);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _TransferSheet(accounts: active),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.account});

  final AccountSummary account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        account.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${account.accountType.labelZh} · ${account.currency}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.primary,
                          ),
                        ),
                      ),
                      if (account.isDefault)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: BentoColors.incomeColor(brightness)
                                .withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '預設',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: BentoColors.incomeColor(brightness),
                            ),
                          ),
                        ),
                      if (account.isArchived)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.outline.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '已封存',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (action) =>
                      _handleAction(context, ref, action),
                  itemBuilder: (context) => [
                    if (!account.isArchived && !account.isDefault)
                      const PopupMenuItem(
                        value: 'default',
                        child: Text('設為預設帳戶'),
                      ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('編輯帳戶'),
                    ),
                    PopupMenuItem(
                      value: account.isArchived ? 'unarchive' : 'archive',
                      child: Text(account.isArchived ? '恢復啟用' : '封存帳戶'),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('刪除（僅未使用的帳戶）'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              formatDisplayMoney(
                account.balance,
                currency: account.currency,
                hideAmounts: hideAmounts,
              ),
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: account.balance < zeroMoney
                    ? BentoColors.expenseColor(brightness)
                    : colorScheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '初始餘額：${formatDisplayMoney(account.initialBalance, currency: account.currency, hideAmounts: hideAmounts)}',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    final service = ref.read(accountsServiceProvider);
    try {
      switch (action) {
        case 'default':
          await service.updateAccount(account.id, isDefault: true);
          bumpLedgerRevision(ref);
          if (context.mounted) {
            showAppSnackBar(context, '已設為預設帳戶');
          }
        case 'edit':
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (_) => _AccountFormSheet(existing: account),
          );
        case 'archive':
          await service.archiveAccount(account.id);
          bumpLedgerRevision(ref);
          if (context.mounted) {
            showAppSnackBar(context, '已封存帳戶「${account.name}」');
          }
        case 'unarchive':
          await service.unarchiveAccount(account.id);
          bumpLedgerRevision(ref);
          if (context.mounted) {
            showAppSnackBar(context, '已恢復帳戶「${account.name}」');
          }
        case 'delete':
          await service.deleteAccount(account.id);
          bumpLedgerRevision(ref);
          if (context.mounted) {
            showAppSnackBar(context, '已刪除帳戶「${account.name}」');
          }
      }
    } on DomainError catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, e.message, isError: true);
      }
    }
  }
}

class _AccountFormSheet extends ConsumerStatefulWidget {
  const _AccountFormSheet({this.existing});

  final AccountSummary? existing;

  @override
  ConsumerState<_AccountFormSheet> createState() => _AccountFormSheetState();
}

class _AccountFormSheetState extends ConsumerState<_AccountFormSheet> {
  final _nameController = TextEditingController();
  final _initialBalanceController = TextEditingController();
  late AccountType _accountType;
  late String _currency;
  late bool _isDefault;
  bool _saving = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _nameController.text = existing.name;
      _initialBalanceController.text =
          formatMoneyString(existing.initialBalance);
      _accountType = existing.accountType;
      _currency = existing.currency;
      _isDefault = existing.isDefault;
    } else {
      _initialBalanceController.text = '0.00';
      _accountType = AccountType.cash;
      _currency = 'HKD';
      _isDefault = false;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _initialBalanceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final Decimal initial;
    try {
      initial = quantizeMoney(_initialBalanceController.text);
    } catch (_) {
      showAppSnackBar(context, '初始餘額格式無效。', isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final service = ref.read(accountsServiceProvider);
      if (_isEditing) {
        await service.updateAccount(
          widget.existing!.id,
          name: _nameController.text,
          accountType: _accountType,
          initialBalance: initial,
          isDefault: _isDefault,
        );
      } else {
        await service.createAccount(
          name: _nameController.text,
          accountType: _accountType,
          initialBalance: initial,
          currency: _currency,
          isDefault: _isDefault,
        );
      }
      bumpLedgerRevision(ref);
      if (mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, _isEditing ? '已更新帳戶' : '已新增帳戶');
      }
    } on DomainError catch (e) {
      if (mounted) {
        showAppSnackBar(context, e.message, isError: true);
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
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing ? '編輯帳戶' : '新增帳戶',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: '帳戶名稱',
                hintText: '例：滙豐銀行 / 八達通',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<AccountType>(
              initialValue: _accountType,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '帳戶類型'),
              items: [
                for (final t in AccountType.values)
                  DropdownMenuItem(
                    value: t,
                    child: Text(
                      t.labelZh,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() => _accountType = val);
                }
              },
            ),
            const SizedBox(height: 12),
            if (!_isEditing) ...[
              DropdownButtonFormField<String>(
                initialValue: _currency,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '幣別'),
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
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _currency = val);
                  }
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _initialBalanceController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(labelText: '初始餘額'),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('設為預設帳戶'),
              value: _isDefault,
              onChanged: (val) => setState(() => _isDefault = val),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '儲存中...' : '儲存'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferSheet extends ConsumerStatefulWidget {
  const _TransferSheet({required this.accounts});

  final List<AccountSummary> accounts;

  @override
  ConsumerState<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends ConsumerState<_TransferSheet> {
  final _amountController = TextEditingController();
  final _toAmountController = TextEditingController();
  final _noteController = TextEditingController();
  late int _fromAccountId;
  late int _toAccountId;
  late DateTime _occurredOn;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _fromAccountId = widget.accounts.first.id;
    _toAccountId = widget.accounts[1].id;
    final now = DateTime.now();
    _occurredOn = DateTime(now.year, now.month, now.day);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _toAmountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) {
      return;
    }
    final Decimal amount;
    try {
      amount = quantizeMoney(_amountController.text);
    } catch (_) {
      showAppSnackBar(context, '請輸入有效的轉出金額。', isError: true);
      return;
    }

    Decimal? toAmount;
    if (_toAmountController.text.trim().isNotEmpty) {
      try {
        toAmount = quantizeMoney(_toAmountController.text);
      } catch (_) {
        showAppSnackBar(context, '轉入金額格式無效。', isError: true);
        return;
      }
    }

    setState(() => _saving = true);
    try {
      await ref.read(transactionsServiceProvider).createTransaction(
            transactionType: TransactionType.transfer,
            accountId: _fromAccountId,
            toAccountId: _toAccountId,
            amount: amount,
            toAmount: toAmount,
            occurredOn: _occurredOn,
            note: _noteController.text,
            baseCurrency: ref.read(defaultCurrencyProvider),
          );
      bumpLedgerRevision(ref);
      if (mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, '已完成帳戶轉帳');
      }
    } on DomainError catch (e) {
      if (mounted) {
        showAppSnackBar(context, e.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final src = widget.accounts.firstWhere((a) => a.id == _fromAccountId);
    final dst = widget.accounts.firstWhere((a) => a.id == _toAccountId);
    final crossCurrency = src.currency != dst.currency;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '帳戶轉帳',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<int>(
              key: ValueKey(_fromAccountId),
              initialValue: _fromAccountId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '轉出帳戶'),
              items: [
                for (final acc in widget.accounts)
                  DropdownMenuItem(
                    value: acc.id,
                    child: Text(
                      '${acc.name} (${acc.currency})',
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
              ],
              onChanged: (val) {
                if (val == null) {
                  return;
                }
                setState(() {
                  _fromAccountId = val;
                  if (_toAccountId == val) {
                    _toAccountId = widget.accounts
                        .firstWhere((a) => a.id != val)
                        .id;
                  }
                });
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: ValueKey(_toAccountId),
              initialValue: _toAccountId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '轉入帳戶'),
              items: [
                for (final acc in widget.accounts.where((a) => a.id != _fromAccountId))
                  DropdownMenuItem(
                    value: acc.id,
                    child: Text(
                      '${acc.name} (${acc.currency})',
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() => _toAccountId = val);
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: '轉出金額 (${src.currency})',
                hintText: '0.00',
              ),
            ),
            if (crossCurrency) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _toAmountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '轉入金額 (${dst.currency}，留空依匯率換算)',
                ),
              ),
            ],
            const SizedBox(height: 12),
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
                }
              },
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(IsoDateTextConverter.formatIsoDate(_occurredOn)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              decoration: const InputDecoration(labelText: '備註（選填）'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(_saving ? '處理中...' : '確認轉帳'),
            ),
          ],
        ),
      ),
    );
  }
}
