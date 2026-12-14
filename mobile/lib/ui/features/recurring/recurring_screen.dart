import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/money.dart';
import '../../../domain/recurring.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../../services/recurring_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';

class RecurringScreen extends ConsumerWidget {
  const RecurringScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(recurringRulesProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '定期自動記帳',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final count = await ref
                  .read(recurringServiceProvider)
                  .processDueRecurringRules(
                    baseCurrency: ref.read(defaultCurrencyProvider),
                  );
              if (count > 0) {
                bumpLedgerRevision(ref);
              }
              if (context.mounted) {
                showAppSnackBar(
                  context,
                  count > 0 ? '已補記 $count 筆到期定期交易' : '目前沒有到期未入帳的規則',
                );
              }
            },
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('檢查到期'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await triggerFxRefresh(ref, force: false);
          bumpLedgerRevision(ref);
          await ref.read(recurringRulesProvider.future);
        },
        child: rulesAsync.when(
          data: (rules) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                if (rules.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '尚無定期自動記帳規則',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '可設定每月固定日期（如 25 號發薪、1 號房租，月底自動對齊 28/29/30 號）、每月第幾個星期幾，或每週固定入帳。',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () => _openRuleSheet(context),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('新增定期規則'),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  for (final rule in rules) ...[
                    _RecurringRuleCard(
                      rule: rule,
                      onEdit: () => _openRuleSheet(context, existing: rule),
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('載入定期規則失敗：$err'),
                ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_add_recurring_rule',
        onPressed: () => _openRuleSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新增規則'),
      ),
    );
  }

  Future<void> _openRuleSheet(
    BuildContext context, {
    RecurringRuleView? existing,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RecurringRuleSheet(existingRule: existing),
    );
  }
}

class _RecurringRuleCard extends ConsumerWidget {
  const _RecurringRuleCard({
    required this.rule,
    required this.onEdit,
  });

  final RecurringRuleView rule;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hideAmounts = ref.watch(privacyHideAmountsProvider);
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final isIncome = rule.transactionType == TransactionType.income;

    return Card(
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rule.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${rule.scheduleLabel} · ${rule.accountName} · ${rule.categoryName}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: rule.isActive,
                    onChanged: (val) async {
                      await ref
                          .read(recurringServiceProvider)
                          .toggleRecurringRule(rule.id, isActive: val);
                      bumpLedgerRevision(ref);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer
                            .withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        rule.isActive
                            ? '下次執行：${IsoDateTextConverter.formatIsoDate(rule.nextRunOn)}'
                            : '已暫停',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                    ),
                    Text(
                      formatDisplayMoney(
                        rule.amount,
                        currency: rule.currency,
                        hideAmounts: hideAmounts,
                        prefix: isIncome ? '+' : '-',
                      ),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: isIncome
                            ? BentoColors.incomeColor(brightness)
                            : BentoColors.expenseColor(brightness),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecurringRuleSheet extends ConsumerStatefulWidget {
  const _RecurringRuleSheet({this.existingRule});

  final RecurringRuleView? existingRule;

  @override
  ConsumerState<_RecurringRuleSheet> createState() => _RecurringRuleSheetState();
}

class _RecurringRuleSheetState extends ConsumerState<_RecurringRuleSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _dayOfMonthController = TextEditingController();

  late TransactionType _txType;
  int? _accountId;
  int? _categoryId;
  late RecurringFrequency _frequency;
  late int _weekday;
  late int _nthWeekday;
  late DateTime _startOn;
  late bool _isActive;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingRule;
    if (existing != null) {
      _nameController.text = existing.name;
      _amountController.text = formatMoneyString(existing.amount);
      _txType = existing.transactionType;
      _accountId = existing.accountId;
      _categoryId = existing.categoryId;
      _frequency = existing.frequency;
      _dayOfMonthController.text = (existing.dayOfMonth ?? 1).toString();
      _weekday = existing.weekday ?? 0;
      _nthWeekday = existing.nthWeekday ?? 1;
      _startOn = existing.startOn;
      _isActive = existing.isActive;
    } else {
      _txType = TransactionType.expense;
      _frequency = RecurringFrequency.monthlyDay;
      final now = DateTime.now();
      _startOn = DateTime(now.year, now.month, now.day);
      _dayOfMonthController.text = now.day.toString();
      _weekday = pythonWeekday(_startOn);
      _nthWeekday = 1;
      _isActive = true;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _dayOfMonthController.dispose();
    super.dispose();
  }

  Future<void> _submit(
    List<AccountSummary> accounts,
    List<Category> catsForType,
  ) async {
    if (_saving) {
      return;
    }
    final Decimal amount;
    try {
      amount = quantizeMoney(_amountController.text);
    } on Object {
      showAppSnackBar(context, '請輸入有效的正數金額。', isError: true);
      return;
    }
    final effAccId =
        _accountId ?? (accounts.isNotEmpty ? accounts.first.id : null);
    final effCatId =
        _categoryId ?? (catsForType.isNotEmpty ? catsForType.first.id : null);
    if (effAccId == null || effCatId == null) {
      showAppSnackBar(context, '請先選擇有效帳戶與分類。', isError: true);
      return;
    }

    int? dom;
    int? wd;
    int? nth;
    if (_frequency == RecurringFrequency.monthlyDay) {
      dom = int.tryParse(_dayOfMonthController.text.trim());
    } else if (_frequency == RecurringFrequency.monthlyNthWeekday) {
      wd = _weekday;
      nth = _nthWeekday;
    } else {
      wd = _weekday;
    }

    setState(() => _saving = true);
    try {
      final service = ref.read(recurringServiceProvider);
      final baseCurrency = ref.read(defaultCurrencyProvider);
      if (widget.existingRule == null) {
        await service.createRecurringRule(
          name: _nameController.text,
          transactionType: _txType,
          accountId: effAccId,
          categoryId: effCatId,
          amount: amount,
          frequency: _frequency,
          dayOfMonth: dom,
          weekday: wd,
          nthWeekday: nth,
          startOn: _startOn,
          isActive: _isActive,
          baseCurrency: baseCurrency,
        );
      } else {
        await service.updateRecurringRule(
          widget.existingRule!.id,
          name: _nameController.text,
          transactionType: _txType,
          accountId: effAccId,
          categoryId: effCatId,
          amount: amount,
          frequency: _frequency,
          dayOfMonth: dom,
          weekday: wd,
          nthWeekday: nth,
          startOn: _startOn,
          isActive: _isActive,
          baseCurrency: baseCurrency,
        );
      }
      bumpLedgerRevision(ref);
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

  Future<void> _deleteRule() async {
    final existing = widget.existingRule;
    if (existing == null || _saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(recurringServiceProvider).deleteRecurringRule(existing.id);
      bumpLedgerRevision(ref);
      if (mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, '已刪除定期規則「${existing.name}」');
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
              final catsForType = allCats
                  .where((c) => c.categoryType == _txType.value)
                  .toList(growable: false);
              final effAccId = accounts.any((a) => a.id == _accountId)
                  ? _accountId
                  : (accounts.isNotEmpty ? accounts.first.id : null);
              final effCatId = catsForType.any((c) => c.id == _categoryId)
                  ? _categoryId
                  : (catsForType.isNotEmpty ? catsForType.first.id : null);

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        widget.existingRule == null ? '新增定期自動記帳' : '編輯定期規則',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (widget.existingRule != null)
                        IconButton(
                          tooltip: '刪除規則',
                          onPressed: _saving ? null : _deleteRule,
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<TransactionType>(
                    segments: const [
                      ButtonSegment(
                        value: TransactionType.expense,
                        label: Text('定期支出'),
                      ),
                      ButtonSegment(
                        value: TransactionType.income,
                        label: Text('定期收入'),
                      ),
                    ],
                    selected: {_txType},
                    onSelectionChanged: (sel) {
                      setState(() {
                        _txType = sel.first;
                        _categoryId = null;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: '項目名稱',
                      hintText: '例如：房租、月薪入帳、電話費',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _amountController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: '金額'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('rr_acc_$effAccId'),
                          initialValue: effAccId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '帳戶'),
                          items: [
                            for (final a in accounts)
                              DropdownMenuItem(
                                value: a.id,
                                child: Text(
                                  '${a.name} (${a.currency})',
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => _accountId = v),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('rr_cat_${_txType.value}_$effCatId'),
                          initialValue: effCatId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '分類'),
                          items: [
                            for (final c in catsForType)
                              DropdownMenuItem(
                                value: c.id,
                                child: Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => _categoryId = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RecurringFrequency>(
                    key: ValueKey('rr_freq_${_frequency.value}'),
                    initialValue: _frequency,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '重複週期'),
                    items: [
                      for (final freq in RecurringFrequency.values)
                        DropdownMenuItem(
                          value: freq,
                          child: Text(
                            freq.labelZh,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _frequency = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_frequency == RecurringFrequency.monthlyDay)
                    TextField(
                      controller: _dayOfMonthController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '每月幾號（1-31，29-31 遇短月自動調整至月底）',
                      ),
                    )
                  else if (_frequency ==
                      RecurringFrequency.monthlyNthWeekday) ...[
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('rr_nth_$_nthWeekday'),
                            initialValue: _nthWeekday,
                            isExpanded: true,
                            decoration:
                                const InputDecoration(labelText: '第幾個'),
                            items: [
                              for (final nth in validRecurringNthValues)
                                DropdownMenuItem(
                                  value: nth,
                                  child: Text(
                                    recurringNthLabels[nth]!,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _nthWeekday = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('rr_wd_$_weekday'),
                            initialValue: _weekday,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: '星期幾'),
                            items: [
                              for (final entry
                                  in recurringWeekdayLabels.entries)
                                DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(
                                    entry.value,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _weekday = v);
                            },
                          ),
                        ),
                      ],
                    ),
                  ] else
                    DropdownButtonFormField<int>(
                      key: ValueKey('rr_wk_$_weekday'),
                      initialValue: _weekday,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '每週星期幾'),
                      items: [
                        for (final entry in recurringWeekdayLabels.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              entry.value,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _weekday = v);
                      },
                    ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _startOn,
                        firstDate: DateTime(2000, 1, 1),
                        lastDate: DateTime(2100, 12, 31),
                      );
                      if (picked != null && mounted) {
                        setState(() => _startOn = picked);
                      }
                    },
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(
                      '開始日期：${IsoDateTextConverter.formatIsoDate(_startOn)}',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '啟用規則',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    value: _isActive,
                    onChanged: (v) => setState(() => _isActive = v),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed:
                        _saving ? null : () => _submit(accounts, catsForType),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(_saving ? '儲存中...' : '儲存定期規則'),
                  ),
                ],
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('載入分類失敗：$e'),
          ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('載入帳戶失敗：$e'),
        ),
      ),
    );
  }
}
