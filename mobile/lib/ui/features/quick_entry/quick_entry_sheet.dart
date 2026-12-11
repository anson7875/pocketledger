import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/amount_calculator.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../../services/quick_entry_service.dart';
import '../../../services/transactions_service.dart';
import '../../theme/bento_theme.dart';
import '../../theme/category_visuals.dart';
import '../../widgets/bento_shared.dart';
import '../receipts/receipt_scan_screen.dart';
import '../settings/settings_screen.dart';

Future<void> showQuickEntrySheet(
  BuildContext context, {
  TransactionView? initialTransaction,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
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
  bool _isShorthandMode = false;
  final _shorthandController = TextEditingController();
  final _toAmountController = TextEditingController();
  final _noteController = TextEditingController();
  final _noteFocusNode = FocusNode();

  late AmountCalculatorState _calc;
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
      _txType = initial.transactionType;
      _calc = AmountCalculatorState.fromDecimal(initial.amount);
      if (initial.toAmount != null) {
        _toAmountController.text = formatMoneyString(initial.toAmount!);
      }
      _noteController.text = initial.note;
      _accountId = initial.accountId;
      _toAccountId = initial.toAccountId;
      _categoryId = initial.categoryId;
      _occurredOn = initial.occurredOn;
    } else {
      _txType = TransactionType.expense;
      _calc = const AmountCalculatorState();
      final now = DateTime.now();
      _occurredOn = DateTime(now.year, now.month, now.day);
    }
  }

  @override
  void dispose() {
    _shorthandController.dispose();
    _toAmountController.dispose();
    _noteController.dispose();
    _noteFocusNode.dispose();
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

  Future<void> _saveIconForm(
    List<AccountSummary> accounts,
    List<Category> categories,
  ) async {
    if (_saving) {
      return;
    }

    final evalRes = _calc.evaluateToResult();
    if (evalRes.error != null) {
      showAppSnackBar(context, evalRes.error!, isError: true);
      return;
    }
    final Decimal parsedAmount = evalRes.state.tryEvaluate()!;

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

    final effectiveToAccountId = _txType == TransactionType.transfer
        ? (_toAccountId ??
            accounts
                .where((a) => a.id != effectiveAccountId)
                .map((a) => a.id)
                .firstOrNull)
        : null;
    if (_txType == TransactionType.transfer && effectiveToAccountId == null) {
      showAppSnackBar(context, '轉帳需要至少兩個不同帳戶。', isError: true);
      return;
    }

    final matchingCategories = categories
        .where((c) => c.categoryType == _txType.value)
        .toList(growable: false);
    final effectiveCategoryId = _txType == TransactionType.transfer
        ? null
        : (matchingCategories.any((c) => c.id == _categoryId)
            ? _categoryId
            : (matchingCategories.isNotEmpty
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
          toAccountId: effectiveToAccountId,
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
          toAccountId: effectiveToAccountId,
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
    _noteFocusNode.unfocus();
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

  Future<void> _pickAccountSheet(
    List<AccountSummary> options, {
    required int? currentId,
    required bool isDestination,
  }) async {
    if (options.isEmpty) {
      showAppSnackBar(context, '沒有可選的帳戶。', isError: true);
      return;
    }
    _noteFocusNode.unfocus();
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isDestination ? '選擇轉入帳戶' : '選擇帳戶',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final acc in options)
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          leading: const Icon(
                            Icons.account_balance_wallet_outlined,
                          ),
                          title: Text(
                            acc.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${acc.currency} · 餘額 ${formatMoney(acc.balance, currency: acc.currency)}',
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          trailing: acc.id == currentId
                              ? Icon(
                                  Icons.check_circle_rounded,
                                  color: Theme.of(sheetContext)
                                      .colorScheme
                                      .primary,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop(acc.id),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected == null || !mounted) {
      return;
    }
    setState(() {
      if (isDestination) {
        _toAccountId = selected;
      } else {
        _accountId = selected;
        if (_toAccountId == selected) {
          _toAccountId = null;
        }
      }
    });
  }

  String _formatDateLabel(DateTime date) {
    final now = DateTime.now();
    final isToday =
        date.year == now.year && date.month == now.month && date.day == now.day;
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    return isToday ? '今天 $mm/$dd' : IsoDateTextConverter.formatIsoDate(date);
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(activeAccountsProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final brightness = Theme.of(context).brightness;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;

    return FractionallySizedBox(
      heightFactor: 0.94,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Material(
          color: scaffoldBg,
          child: Column(
            children: [
              // Compact Drag Indicator
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .outline
                        .withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              // Top Navigation Bar
              _buildTopBar(context, brightness),
              // Body Content
              if (_isShorthandMode && !_isEditing)
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
                    child: _buildShorthandView(context),
                  ),
                )
              else
                Expanded(
                  child: accountsAsync.when(
                    data: (accounts) => categoriesAsync.when(
                      data: (categories) => _buildIconFirstBody(
                        context,
                        accounts,
                        categories,
                        bottomInset,
                      ),
                      loading: () => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      error: (err, _) => Center(child: Text('載入分類失敗：$err')),
                    ),
                    loading: () => const Center(
                      child: CircularProgressIndicator(),
                    ),
                    error: (err, _) => Center(child: Text('載入帳戶失敗：$err')),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, Brightness brightness) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: '關閉',
            constraints: const BoxConstraints.tightFor(width: 38, height: 38),
            padding: EdgeInsets.zero,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 22),
          ),
          Expanded(
            child: Center(
              child: _isShorthandMode && !_isEditing
                  ? const Text(
                      '單行快捷記帳',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  : _TypeSegmentedPill(
                      selected: _txType,
                      brightness: brightness,
                      colorScheme: colorScheme,
                      onChanged: (next) {
                        setState(() {
                          _txType = next;
                          _categoryId = null;
                        });
                      },
                    ),
            ),
          ),
          if (!_isEditing) ...[
            IconButton(
              tooltip: _isShorthandMode ? '返回圖示記帳' : '文字快捷模式',
              constraints: const BoxConstraints.tightFor(width: 38, height: 38),
              padding: EdgeInsets.zero,
              onPressed: () {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _isShorthandMode = !_isShorthandMode);
              },
              icon: Icon(
                _isShorthandMode
                    ? Icons.grid_view_rounded
                    : Icons.keyboard_alt_outlined,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: '掃描收據',
              constraints: const BoxConstraints.tightFor(width: 38, height: 38),
              padding: EdgeInsets.zero,
              onPressed: () async {
                final nav = Navigator.of(context);
                nav.pop();
                await nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReceiptScanScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.document_scanner_outlined, size: 20),
            ),
          ] else
            const SizedBox(width: 38),
        ],
      ),
    );
  }

  Widget _buildIconFirstBody(
    BuildContext context,
    List<AccountSummary> accounts,
    List<Category> categories,
    double bottomInset,
  ) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final baseCurrency = ref.watch(defaultCurrencyProvider);

    final matchingCategories = categories
        .where((c) => c.categoryType == _txType.value)
        .toList(growable: false);

    final effectiveAccountId =
        _accountId ?? (accounts.isNotEmpty ? accounts.first.id : null);
    final effectiveToAccountId = _toAccountId ??
        accounts
            .where((a) => a.id != effectiveAccountId)
            .map((a) => a.id)
            .firstOrNull;
    final selectedCategory =
        matchingCategories.where((c) => c.id == _categoryId).firstOrNull ??
            matchingCategories.firstOrNull;

    final srcAccount =
        accounts.where((a) => a.id == effectiveAccountId).firstOrNull;
    final dstAccount =
        accounts.where((a) => a.id == effectiveToAccountId).firstOrNull;
    final activeCurrency = srcAccount?.currency ?? baseCurrency;
    final currencyPrefix =
        activeCurrency.toUpperCase() == 'HKD' ? r'HK$' : activeCurrency;

    final showCrossCurrencyToAmount = _txType == TransactionType.transfer &&
        srcAccount != null &&
        dstAccount != null &&
        srcAccount.currency != dstAccount.currency;

    final heroVisual = categoryVisualForTransaction(
      _txType,
      selectedCategory?.name,
    );
    final heroTitle = _txType == TransactionType.transfer
        ? '帳戶轉帳'
        : (selectedCategory?.name ?? _txType.labelZh);
    final previewAmount = _calc.previewValue;

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Hero Amount & Optional Name Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: BentoColors.cardBorderColor(brightness),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _noteFocusNode.unfocus(),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
                              decoration: BoxDecoration(
                                color: heroVisual
                                    .bg(brightness)
                                    .withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CategoryIconBadge(
                                    visual: heroVisual,
                                    size: 32,
                                    iconSize: 18,
                                    borderRadius: 10,
                                  ),
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 96,
                                    ),
                                    child: Text(
                                      heroTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: heroVisual.fg(brightness),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      '$currencyPrefix ${_calc.formattedExpression}',
                                      style: TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w800,
                                        color: colorScheme.onSurface,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_calc.hasOperator)
                                    Text(
                                      previewAmount != null
                                          ? '= ${formatMoney(previewAmount, currency: activeCurrency)}'
                                          : '算式未完成',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: colorScheme.primary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 18,
                        color: BentoColors.cardBorderColor(brightness),
                      ),
                      TextField(
                        controller: _noteController,
                        focusNode: _noteFocusNode,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _noteFocusNode.unfocus(),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: brightness == Brightness.dark
                              ? BentoColors.darkChrome
                              : BentoColors.lightScaffold,
                          hintText: _txType == TransactionType.transfer
                              ? '項目名稱／備註（選填）'
                              : '項目名稱（選填），例：午餐、咖啡',
                          prefixIcon: PhosphorIcon(
                            PhosphorIconsDuotone.tag,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _MetadataPill(
                            icon: Icons.account_balance_wallet_outlined,
                            label: srcAccount != null
                                ? '${srcAccount.name} · ${srcAccount.currency}'
                                : '尚無帳戶',
                            onTap: () => _pickAccountSheet(
                              accounts,
                              currentId: effectiveAccountId,
                              isDestination: false,
                            ),
                          ),
                          if (_txType == TransactionType.transfer) ...[
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 16,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            _MetadataPill(
                              icon: Icons.login_rounded,
                              label: dstAccount != null
                                  ? '${dstAccount.name} · ${dstAccount.currency}'
                                  : '選擇轉入帳戶',
                              onTap: () => _pickAccountSheet(
                                accounts
                                    .where((a) => a.id != effectiveAccountId)
                                    .toList(growable: false),
                                currentId: effectiveToAccountId,
                                isDestination: true,
                              ),
                            ),
                          ],
                          _MetadataPill(
                            icon: Icons.calendar_today_outlined,
                            label: _formatDateLabel(_occurredOn),
                            onTap: _pickDate,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                if (showCrossCurrencyToAmount) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _toAmountController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          '轉入金額 (${dstAccount.currency}，留空則依匯率換算)',
                      hintText: '自動依匯率計算',
                    ),
                  ),
                ],

                if (_txType != TransactionType.transfer) ...[
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '選擇分類',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          _noteFocusNode.unfocus();
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const SettingsScreen(),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          '管理',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (matchingCategories.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Center(
                        child: Text(
                          '尚未建立分類，請先到設定新增。',
                          style: TextStyle(color: colorScheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: matchingCategories.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 0.82,
                      ),
                      itemBuilder: (context, index) {
                        final cat = matchingCategories[index];
                        final visual = categoryVisualForName(
                          cat.name,
                          isIncome: _txType == TransactionType.income,
                        );
                        final isSelected = selectedCategory?.id == cat.id;
                        final fg = visual.fg(brightness);
                        final bg = visual.bg(brightness);

                        return Semantics(
                          button: true,
                          selected: isSelected,
                          label: '分類 ${cat.name}',
                          excludeSemantics: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              _noteFocusNode.unfocus();
                              setState(() => _categoryId = cat.id);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? bg.withValues(
                                        alpha: brightness == Brightness.dark
                                            ? 0.42
                                            : 0.36,
                                      )
                                    : colorScheme.surface.withValues(
                                        alpha: brightness == Brightness.dark
                                            ? 0.6
                                            : 0.75,
                                      ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected
                                      ? fg
                                      : BentoColors.cardBorderColor(brightness),
                                  width: isSelected ? 1.8 : 1.0,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  CategoryIconBadge(
                                    visual: visual,
                                    size: 42,
                                    iconSize: 21,
                                    borderRadius: 13,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    cat.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: isSelected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: isSelected
                                          ? fg
                                          : colorScheme.onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ],
            ),
          ),
        ),

        // Bottom Keypad or Keyboard Accessory Bar
        if (bottomInset > 0)
          Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: _KeyboardAccessoryBar(
              saving: _saving,
              isEditing: _isEditing,
              onDoneTyping: () => _noteFocusNode.unfocus(),
              onSave: () {
                _noteFocusNode.unfocus();
                _saveIconForm(accounts, categories);
              },
            ),
          )
        else
          _NumericKeypadPanel(
            hasOperator: _calc.hasOperator,
            saving: _saving,
            isEditing: _isEditing,
            onDigit: (d) => setState(() => _calc = _calc.inputDigit(d)),
            onDecimal: () => setState(() => _calc = _calc.inputDecimal()),
            onOperator: (op) => setState(() => _calc = _calc.inputOperator(op)),
            onBackspace: () => setState(() => _calc = _calc.backspace()),
            onClear: () => setState(() => _calc = _calc.clear()),
            onEvaluate: () {
              final res = _calc.evaluateToResult();
              if (res.error != null) {
                showAppSnackBar(context, res.error!, isError: true);
                return;
              }
              setState(() => _calc = res.state);
            },
            onSave: () => _saveIconForm(accounts, categories),
          ),
      ],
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
}

class _TypeSegmentedPill extends StatelessWidget {
  const _TypeSegmentedPill({
    required this.selected,
    required this.brightness,
    required this.colorScheme,
    required this.onChanged,
  });

  final TransactionType selected;
  final Brightness brightness;
  final ColorScheme colorScheme;
  final ValueChanged<TransactionType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: brightness == Brightness.dark
            ? BentoColors.darkSurfaceElevated
            : const Color(0xFFE8EDF5),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final type in TransactionType.values)
            GestureDetector(
              onTap: () => onChanged(type),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: selected == type
                      ? colorScheme.surface
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  type.labelZh,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        selected == type ? FontWeight.w800 : FontWeight.w600,
                    color: selected == type
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MetadataPill extends StatelessWidget {
  const _MetadataPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: brightness == Brightness.dark
              ? BentoColors.darkChrome
              : BentoColors.lightScaffold,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: BentoColors.cardBorderColor(brightness),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: colorScheme.primary),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 145),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyboardAccessoryBar extends StatelessWidget {
  const _KeyboardAccessoryBar({
    required this.saving,
    required this.isEditing,
    required this.onDoneTyping,
    required this.onSave,
  });

  final bool saving;
  final bool isEditing;
  final VoidCallback onDoneTyping;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          top: BorderSide(color: BentoColors.cardBorderColor(brightness)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          OutlinedButton.icon(
            onPressed: onDoneTyping,
            icon: const Icon(Icons.dialpad_rounded, size: 16),
            label: const Text('顯示數字鍵盤'),
          ),
          FilledButton.icon(
            onPressed: saving ? null : onSave,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(saving ? '儲存中...' : (isEditing ? '更新' : '儲存')),
          ),
        ],
      ),
    );
  }
}

class _NumericKeypadPanel extends StatelessWidget {
  const _NumericKeypadPanel({
    required this.hasOperator,
    required this.saving,
    required this.isEditing,
    required this.onDigit,
    required this.onDecimal,
    required this.onOperator,
    required this.onBackspace,
    required this.onClear,
    required this.onEvaluate,
    required this.onSave,
  });

  final bool hasOperator;
  final bool saving;
  final bool isEditing;
  final ValueChanged<String> onDigit;
  final VoidCallback onDecimal;
  final ValueChanged<String> onOperator;
  final VoidCallback onBackspace;
  final VoidCallback onClear;
  final VoidCallback onEvaluate;
  final VoidCallback onSave;

  static const double _rowHeight = 44;
  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final keyBg = brightness == Brightness.dark
        ? BentoColors.darkSurfaceElevated
        : const Color(0xFFF1F5F9);
    final opBg = brightness == Brightness.dark
        ? const Color(0xFF064E3B)
        : BentoColors.lightEmeraldSoft;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          top: BorderSide(color: BentoColors.cardBorderColor(brightness)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Columns 1–3: Digits + '.' + Backspace
            Expanded(
              flex: 3,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildDigitRow(['7', '8', '9'], keyBg, colorScheme.onSurface),
                  const SizedBox(height: _gap),
                  _buildDigitRow(['4', '5', '6'], keyBg, colorScheme.onSurface),
                  const SizedBox(height: _gap),
                  _buildDigitRow(['1', '2', '3'], keyBg, colorScheme.onSurface),
                  const SizedBox(height: _gap),
                  Row(
                    children: [
                      Expanded(
                        child: _KeypadButton(
                          height: _rowHeight,
                          background: keyBg,
                          foreground: colorScheme.onSurface,
                          onTap: onDecimal,
                          child: const Text(
                            '.',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: _gap),
                      Expanded(
                        child: _KeypadButton(
                          height: _rowHeight,
                          background: keyBg,
                          foreground: colorScheme.onSurface,
                          onTap: () => onDigit('0'),
                          child: const Text(
                            '0',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: _gap),
                      Expanded(
                        child: _KeypadButton(
                          height: _rowHeight,
                          background: keyBg,
                          foreground: colorScheme.onSurfaceVariant,
                          semanticLabel: '退格',
                          onTap: onBackspace,
                          onLongPress: onClear,
                          child: PhosphorIcon(
                            PhosphorIconsDuotone.backspace,
                            size: 22,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: _gap),
            // Column 4: +, -, and Primary '=' / '儲存' Action
            Expanded(
              flex: 1,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _KeypadButton(
                    height: _rowHeight,
                    background: opBg,
                    foreground: colorScheme.primary,
                    onTap: () => onOperator('+'),
                    child: const Text(
                      '+',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: _gap),
                  _KeypadButton(
                    height: _rowHeight,
                    background: opBg,
                    foreground: colorScheme.primary,
                    onTap: () => onOperator('-'),
                    child: const Text(
                      '-',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: _gap),
                  _KeypadButton(
                    height: (_rowHeight * 2) + _gap,
                    background: colorScheme.primary,
                    foreground: colorScheme.onPrimary,
                    onTap: saving ? null : (hasOperator ? onEvaluate : onSave),
                    child: saving
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: colorScheme.onPrimary,
                            ),
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: hasOperator
                                ? [
                                    const Text(
                                      '=',
                                      style: TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w800,
                                        height: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      '等於',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ]
                                : [
                                    Icon(
                                      Icons.check_rounded,
                                      size: 24,
                                      color: colorScheme.onPrimary,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isEditing ? '更新' : '儲存',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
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

  Widget _buildDigitRow(
    List<String> digits,
    Color background,
    Color foreground,
  ) {
    return Row(
      children: [
        for (var i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          Expanded(
            child: _KeypadButton(
              height: _rowHeight,
              background: background,
              foreground: foreground,
              onTap: () => onDigit(digits[i]),
              child: Text(
                digits[i],
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _KeypadButton extends StatelessWidget {
  const _KeypadButton({
    required this.height,
    required this.background,
    required this.foreground,
    required this.child,
    this.semanticLabel,
    this.onTap,
    this.onLongPress,
  });

  final double height;
  final Color background;
  final Color foreground;
  final Widget child;
  final String? semanticLabel;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: height,
            child: Center(
              child: DefaultTextStyle.merge(
                style: TextStyle(color: foreground),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
