import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../../services/quick_entry_service.dart';
import '../../../services/transactions_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';
import '../receipts/receipt_scan_screen.dart';

Future<void> showQuickEntrySheet(
  BuildContext context, {
  TransactionView? initialTransaction,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => QuickEntrySheet(initialTransaction: initialTransaction),
  );
}

class QuickEntrySheet extends ConsumerStatefulWidget {
  const QuickEntrySheet({super.key, this.initialTransaction});

  final TransactionView? initialTransaction;

  @override
  ConsumerState<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends ConsumerState<QuickEntrySheet> {
  late bool _isFullForm;
  final _shorthandController = TextEditingController();
  final _amountController = TextEditingController();
  final _toAmountController = TextEditingController();
  final _noteController = TextEditingController();

  QuickEntryPreview? _preview;
  String? _previewError;
  bool _saving = false;

  late TransactionType _txType;
  int? _accountId;
  int? _toAccountId;
  int? _categoryId;
  late DateTime _occurredOn;

  bool get _isEditing => widget.initialTransaction != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTransaction;
    if (initial != null) {
      _isFullForm = true;
      _txType = initial.transactionType;
      _amountController.text = formatMoneyString(initial.amount);
      if (initial.toAmount != null) {
        _toAmountController.text = formatMoneyString(initial.toAmount!);
      }
      _noteController.text = initial.note;
      _accountId = initial.accountId;
      _toAccountId = initial.toAccountId;
      _categoryId = initial.categoryId;
      _occurredOn = initial.occurredOn;
    } else {
      _isFullForm = false;
      _txType = TransactionType.expense;
      final now = DateTime.now();
      _occurredOn = DateTime(now.year, now.month, now.day);
    }
  }

  @override
  void dispose() {
    _shorthandController.dispose();
    _amountController.dispose();
    _toAmountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _updatePreview(String raw) async {
    if (raw.trim().isEmpty) {
      setState(() {
        _preview = null;
        _previewError = null;
      });
      return;
    }
    try {
      final result =
          await ref.read(quickEntryServiceProvider).previewQuickEntry(raw);
      if (!mounted) {
        return;
      }
      setState(() {
        _preview = result;
        _previewError = null;
      });
    } on DomainError catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _preview = null;
        _previewError = e.message;
      });
    }
  }

  Future<void> _saveShorthand() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      final baseCurrency = ref.read(defaultCurrencyProvider);
      final created =
          await ref.read(quickEntryServiceProvider).createQuickEntry(
                _shorthandController.text,
                baseCurrency: baseCurrency,
              );
      bumpLedgerRevision(ref);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      showAppSnackBar(
        context,
        '已記錄 ${created.transactionType.labelZh} ${formatMoney(created.amount, currency: created.currency)}',
      );
    } on DomainError catch (e) {
      if (mounted) {
        setState(() => _previewError = e.message);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _saveFullForm(
    List<AccountSummary> accounts,
    List<Category> categories,
  ) async {
    if (_saving) {
      return;
    }

    final Decimal parsedAmount;
    try {
      parsedAmount = quantizeMoney(_amountController.text);
    } catch (_) {
      showAppSnackBar(context, '請輸入有效的正數金額。', isError: true);
      return;
    }

    Decimal? parsedToAmount;
    if (_txType == TransactionType.transfer &&
        _toAmountController.text.trim().isNotEmpty) {
      try {
        parsedToAmount = quantizeMoney(_toAmountController.text);
      } catch (_) {
        showAppSnackBar(context, '轉入金額格式無效。', isError: true);
        return;
      }
    }

    final effectiveAccountId =
        _accountId ?? (accounts.isNotEmpty ? accounts.first.id : null);
    if (effectiveAccountId == null) {
      showAppSnackBar(context, '請先建立至少一個帳戶。', isError: true);
      return;
    }

    final matchingCategories = categories
        .where((c) => c.categoryType == _txType.value)
        .toList(growable: false);
    final effectiveCategoryId = _txType == TransactionType.transfer
        ? null
        : (_categoryId ??
            (matchingCategories.isNotEmpty
                ? matchingCategories.first.id
                : null));

    setState(() => _saving = true);
    try {
      final txService = ref.read(transactionsServiceProvider);
      final baseCurrency = ref.read(defaultCurrencyProvider);

      if (_isEditing) {
        await txService.updateTransaction(
          widget.initialTransaction!.id,
          transactionType: _txType,
          accountId: effectiveAccountId,
          toAccountId:
              _txType == TransactionType.transfer ? _toAccountId : null,
          toAmount: parsedToAmount,
          categoryId: effectiveCategoryId,
          amount: parsedAmount,
          occurredOn: _occurredOn,
          note: _noteController.text,
          baseCurrency: baseCurrency,
        );
      } else {
        await txService.createTransaction(
          transactionType: _txType,
          accountId: effectiveAccountId,
          toAccountId:
              _txType == TransactionType.transfer ? _toAccountId : null,
          toAmount: parsedToAmount,
          categoryId: effectiveCategoryId,
          amount: parsedAmount,
          occurredOn: _occurredOn,
          note: _noteController.text,
          baseCurrency: baseCurrency,
        );
      }

      bumpLedgerRevision(ref);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      showAppSnackBar(context, _isEditing ? '已更新交易紀錄' : '已新增交易紀錄');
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

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _occurredOn,
      firstDate: DateTime(2000, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() => _occurredOn = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(activeAccountsProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _isEditing ? '編輯交易' : '新增記帳',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (!_isEditing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '掃描收據',
                        onPressed: () async {
                          final nav = Navigator.of(context);
                          nav.pop();
                          await nav.push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ReceiptScanScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.document_scanner_outlined),
                      ),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('快捷')),
                          ButtonSegment(value: true, label: Text('表單')),
                        ],
                        selected: {_isFullForm},
                        onSelectionChanged: (sel) {
                          setState(() => _isFullForm = sel.first);
                        },
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (!_isFullForm)
              _buildShorthandView(context)
            else
              accountsAsync.when(
                data: (accounts) => categoriesAsync.when(
                  data: (categories) =>
                      _buildFullFormView(context, accounts, categories),
                  loading: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                  ),
                  error: (err, _) => Text('載入分類失敗：$err'),
                ),
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(),
                  ),
                ),
                error: (err, _) => Text('載入帳戶失敗：$err'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildShorthandView(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _shorthandController,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onChanged: _updatePreview,
          onSubmitted: (_) => _saveShorthand(),
          decoration: const InputDecoration(
            labelText: '單行快捷記帳',
            hintText: '例：晚餐 240 #餐飲 @現金  或  +薪水 18000 #薪資',
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ActionChip(
              label: const Text('午餐 65 #餐飲'),
              onPressed: () {
                _shorthandController.text = '午餐 65 #餐飲';
                _updatePreview(_shorthandController.text);
              },
            ),
            ActionChip(
              label: const Text('交通 12 #交通'),
              onPressed: () {
                _shorthandController.text = '交通 12 #交通';
                _updatePreview(_shorthandController.text);
              },
            ),
            ActionChip(
              label: const Text('+薪資 20000 #薪資'),
              onPressed: () {
                _shorthandController.text = '+薪資 20000 #薪資';
                _updatePreview(_shorthandController.text);
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_previewError != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: brightness == Brightness.dark
                  ? BentoColors.darkExpenseSoft
                  : BentoColors.lightExpenseSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              _previewError!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: BentoColors.expenseColor(brightness),
              ),
            ),
          ),
        if (_preview != null)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: BentoColors.cardBorderColor(brightness)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_preview!.transactionType.labelZh} · ${_preview!.accountName}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.primary,
                      ),
                    ),
                    Text(
                      formatMoney(
                        _preview!.amount,
                        currency: _preview!.currency,
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Chip(
                      label: Text(
                        _preview!.categoryWillBeCreated
                            ? '#${_preview!.categoryName}（將自動建立）'
                            : '#${_preview!.categoryName}',
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (_preview!.note.isNotEmpty)
                      Chip(
                        label: Text(_preview!.note),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : _saveShorthand,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(_saving ? '儲存中...' : '立即記帳'),
        ),
      ],
    );
  }

  Widget _buildFullFormView(
    BuildContext context,
    List<AccountSummary> accounts,
    List<Category> categories,
  ) {
    final matchingCategories = categories
        .where((c) => c.categoryType == _txType.value)
        .toList(growable: false);

    final effectiveAccountId = _accountId ??
        (accounts.isNotEmpty ? accounts.first.id : null);
    final effectiveToAccountId = _toAccountId ??
        accounts
            .where((a) => a.id != effectiveAccountId)
            .map((a) => a.id)
            .firstOrNull;
    final effectiveCategoryId =
        matchingCategories.any((c) => c.id == _categoryId)
            ? _categoryId
            : (matchingCategories.isNotEmpty
                ? matchingCategories.first.id
                : null);

    final srcAccount = accounts
        .where((a) => a.id == effectiveAccountId)
        .firstOrNull;
    final dstAccount = accounts
        .where((a) => a.id == effectiveToAccountId)
        .firstOrNull;
    final showCrossCurrencyToAmount = _txType == TransactionType.transfer &&
        srcAccount != null &&
        dstAccount != null &&
        srcAccount.currency != dstAccount.currency;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<TransactionType>(
          segments: const [
            ButtonSegment(
              value: TransactionType.expense,
              label: Text('支出'),
            ),
            ButtonSegment(
              value: TransactionType.income,
              label: Text('收入'),
            ),
            ButtonSegment(
              value: TransactionType.transfer,
              label: Text('轉帳'),
            ),
          ],
          selected: {_txType},
          onSelectionChanged: (sel) {
            setState(() {
              _txType = sel.first;
              _categoryId = null;
              if (_txType == TransactionType.transfer) {
                _toAccountId = effectiveToAccountId;
              }
            });
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amountController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText:
                '金額${srcAccount != null ? ' (${srcAccount.currency})' : ''}',
            hintText: '0.00',
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          key: ValueKey(effectiveAccountId),
          initialValue: effectiveAccountId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: _txType == TransactionType.transfer ? '轉出帳戶' : '帳戶',
          ),
          items: [
            for (final acc in accounts)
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
            setState(() {
              _accountId = val;
              if (_toAccountId == val) {
                _toAccountId = accounts
                    .where((a) => a.id != val)
                    .map((a) => a.id)
                    .firstOrNull;
              }
            });
          },
        ),
        if (_txType == TransactionType.transfer) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: ValueKey(effectiveToAccountId),
            initialValue: effectiveToAccountId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '轉入帳戶'),
            items: [
              for (final acc in accounts.where((a) => a.id != effectiveAccountId))
                DropdownMenuItem(
                  value: acc.id,
                  child: Text(
                    '${acc.name} (${acc.currency})',
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
            ],
            onChanged: (val) => setState(() => _toAccountId = val),
          ),
          if (showCrossCurrencyToAmount) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _toAmountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: '轉入金額 (${dstAccount.currency}，留空則依匯率換算)',
                hintText: '自動依匯率計算',
              ),
            ),
          ],
        ] else ...[
          const SizedBox(height: 12),
          const Text(
            '分類',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final cat in matchingCategories)
                ChoiceChip(
                  label: Text(cat.name),
                  selected: effectiveCategoryId == cat.id,
                  onSelected: (_) => setState(() => _categoryId = cat.id),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(IsoDateTextConverter.formatIsoDate(_occurredOn)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _noteController,
          decoration: const InputDecoration(
            labelText: '備註（選填）',
            hintText: '例：與同事午餐',
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving
              ? null
              : () {
                  if (_txType == TransactionType.transfer) {
                    _toAccountId ??= effectiveToAccountId;
                  }
                  _saveFullForm(accounts, categories);
                },
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(_saving ? '儲存中...' : (_isEditing ? '儲存變更' : '儲存交易')),
        ),
      ],
    );
  }
}
