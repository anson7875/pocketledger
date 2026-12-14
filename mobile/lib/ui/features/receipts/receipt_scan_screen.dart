import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../data/db/database.dart';
import '../../../domain/enums.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/accounts_service.dart';
import '../../../services/groups_service.dart';
import '../../../services/receipts_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';
import '../groups/group_detail_screen.dart';

class ReceiptScanScreen extends ConsumerStatefulWidget {
  const ReceiptScanScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<ReceiptScanScreen> createState() => _ReceiptScanScreenState();
}

class _ReceiptScanScreenState extends ConsumerState<ReceiptScanScreen> {
  final TextEditingController _pasteController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  bool _showPasteInput = false;
  bool _scanning = false;
  bool _saving = false;

  ReceiptScanPreview? _preview;
  Set<int> _selectedItems = <int>{};
  String _selectedCurrency = 'HKD';
  bool _convertToAccountCurrency = true;
  Decimal? _baseFxRate;
  Decimal? _accountFxRate;
  int? _accountId;
  int? _categoryId;
  int? _selectedGroupId;
  DateTime _occurredOn = DateTime.now();

  @override
  void dispose() {
    _pasteController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _scanFromCamera() async {
    if (_scanning) {
      return;
    }
    setState(() => _scanning = true);
    try {
      final scanner = ref.read(offlineOcrScannerProvider);
      final boxes = await scanner.scanFromCamera();
      if (boxes == null) {
        return;
      }
      final baseCurrency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptBoxes(
            boxes,
            currency: baseCurrency,
            baseCurrency: baseCurrency,
          );
      _applyPreview(preview);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } catch (exc) {
      if (mounted) {
        showAppSnackBar(context, '收據掃描發生未預期錯誤：$exc', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  Future<void> _scanFromGallery() async {
    if (_scanning) {
      return;
    }
    setState(() => _scanning = true);
    try {
      final scanner = ref.read(offlineOcrScannerProvider);
      final boxes = await scanner.scanFromGallery();
      if (boxes == null) {
        return;
      }
      final baseCurrency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptBoxes(
            boxes,
            currency: baseCurrency,
            baseCurrency: baseCurrency,
          );
      _applyPreview(preview);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } catch (exc) {
      if (mounted) {
        showAppSnackBar(context, '相簿選圖辨識發生錯誤：$exc', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  Future<void> _scanPastedText() async {
    if (_scanning) {
      return;
    }
    setState(() => _scanning = true);
    try {
      final baseCurrency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptText(
            _pasteController.text,
            currency: baseCurrency,
            baseCurrency: baseCurrency,
          );
      _applyPreview(preview);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  void _applyPreview(ReceiptScanPreview preview) {
    if (!mounted) {
      return;
    }
    setState(() {
      _preview = preview;
      _selectedItems = {
        for (var i = 0; i < preview.items.length; i++) i,
      };
      _selectedCurrency = supportedCurrencyCodes.contains(preview.currency)
          ? preview.currency
          : preview.baseCurrency;
      _convertToAccountCurrency = true;
      _baseFxRate = preview.fxRate;
      _accountFxRate = null;
      _amountController.text = preview.totalAmount != null
          ? formatMoneyString(preview.totalAmount!)
          : '';
      _noteController.text = preview.suggestedNote;
      _accountId = preview.suggestedAccountId;
      _categoryId = preview.suggestedCategoryId;
      _occurredOn = preview.occurredOn;
    });
    Future.microtask(_refreshLiveFxRates);
  }

  Future<void> _refreshLiveFxRates() async {
    final targetCur = _selectedCurrency;
    final baseCur = ref.read(defaultCurrencyProvider);
    final fxSvc = ref.read(fxServiceProvider);
    final accounts = ref.read(activeAccountsProvider).valueOrNull ?? const [];
    final selectedAcc = accounts.where((a) => a.id == _accountId).firstOrNull ??
        accounts.firstOrNull;
    final accCur = selectedAcc?.currency ?? baseCur;

    Decimal? nextBaseRate;
    Decimal? nextAccRate;
    try {
      await fxSvc.seedDefaultExchangeRates(baseCurrency: baseCur);
      nextBaseRate = targetCur == baseCur
          ? oneRate
          : await fxSvc.resolveRate(
              fromCurrency: targetCur,
              toCurrency: baseCur,
              asOfDate: _occurredOn,
            );
      nextAccRate = targetCur == accCur
          ? oneRate
          : await fxSvc.resolveRate(
              fromCurrency: targetCur,
              toCurrency: accCur,
              asOfDate: _occurredOn,
            );
    } on DomainError {
      nextBaseRate = targetCur == baseCur ? oneRate : null;
      nextAccRate = targetCur == accCur ? oneRate : null;
    }

    if (!mounted || _selectedCurrency != targetCur) {
      return;
    }
    setState(() {
      _baseFxRate = nextBaseRate;
      _accountFxRate = nextAccRate;
    });
  }

  Decimal? _tryParseEnteredAmount() {
    try {
      final q = quantizeMoney(_amountController.text);
      return q > zeroMoney ? q : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _handoffToGroup(int groupId) async {
    try {
      final detail = await ref.read(groupsServiceProvider).getGroup(groupId);
      if (!mounted) {
        return;
      }
      if (detail.members.isEmpty) {
        showAppSnackBar(context, '該群組尚無成員，請先至群組新增成員後再分帳。', isError: true);
        return;
      }
      await showGroupExpenseSheet(
        context,
        detail: detail,
        prefillDescription: _noteController.text.trim(),
        prefillAmount: _tryParseEnteredAmount(),
        prefillCurrency: _selectedCurrency,
        prefillOccurredOn: _occurredOn,
      );
      if (mounted) {
        ref.invalidate(groupsProvider);
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }

  void _syncAmountFromSelectedItems() {
    final preview = _preview;
    if (preview == null) {
      return;
    }
    var sum = zeroMoney;
    for (final idx in _selectedItems) {
      if (idx >= 0 && idx < preview.items.length) {
        sum += preview.items[idx].amount;
      }
    }
    setState(() {
      _amountController.text = sum > zeroMoney
          ? formatMoneyString(quantizeMoney(sum))
          : '0.00';
    });
  }

  Future<void> _confirmExpense(
    List<AccountSummary> accounts,
    List<Category> expenseCategories,
  ) async {
    final preview = _preview;
    if (preview == null || _saving) {
      return;
    }

    final Decimal parsedAmount;
    try {
      parsedAmount = quantizeMoney(_amountController.text);
    } catch (_) {
      showAppSnackBar(context, '請輸入有效的正數金額。', isError: true);
      return;
    }

    final effectiveAccountId =
        _accountId ?? (accounts.isNotEmpty ? accounts.first.id : null);
    final effectiveCategoryId = _categoryId ??
        (expenseCategories.isNotEmpty ? expenseCategories.first.id : null);

    if (effectiveAccountId == null) {
      showAppSnackBar(context, '請先建立至少一個啟用帳戶。', isError: true);
      return;
    }
    if (effectiveCategoryId == null) {
      showAppSnackBar(context, '請選擇支出分類。', isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final created =
          await ref.read(receiptsServiceProvider).confirmReceiptExpense(
                accountId: effectiveAccountId,
                categoryId: effectiveCategoryId,
                amount: parsedAmount,
                occurredOn: _occurredOn,
                note: _noteController.text,
                receiptFingerprint: preview.fingerprint,
                receiptCurrency: _selectedCurrency,
                convertToAccountCurrency: _convertToAccountCurrency,
                baseCurrency: ref.read(defaultCurrencyProvider),
              );
      bumpLedgerRevision(ref);
      if (!mounted) {
        return;
      }
      if (widget.embedded) {
        setState(() {
          _preview = null;
          _selectedItems = <int>{};
          _selectedCurrency = ref.read(defaultCurrencyProvider);
          _convertToAccountCurrency = true;
          _baseFxRate = null;
          _accountFxRate = null;
          _amountController.clear();
          _noteController.clear();
          _pasteController.clear();
          _showPasteInput = false;
          _accountId = null;
          _categoryId = null;
          _occurredOn = DateTime.now();
        });
        ref.read(activeTabProvider.notifier).state = AppTabs.overview;
      } else {
        Navigator.of(context).pop();
      }
      showAppSnackBar(
        context,
        '已從收據入帳 ${formatMoney(created.amount, currency: created.currency)}',
      );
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
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final accountsAsync = ref.watch(activeAccountsProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);

    final body = ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        widget.embedded ? 96 : 36,
      ),
      children: [
          // Privacy-by-Design Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BentoColors.cardBorderColor(brightness)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本機離線 OCR・影像僅在記憶體辨識，絕不儲存原圖或上傳雲端',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '支援自動辨識：HKD、JPY、TWD、CNY、USD、EUR、GBP、KRW、SGD、AUD、CAD（其餘預設 HKD，掃描後可手動切換）',
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.primary.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Capture & Input Controls
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _scanning ? null : _scanFromCamera,
                          icon: const Icon(Icons.photo_camera_outlined, size: 18),
                          label: const Text('即時拍照'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _scanning ? null : _scanFromGallery,
                          icon: const Icon(Icons.photo_library_outlined, size: 18),
                          label: const Text('相簿選圖'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _scanning
                        ? null
                        : () => setState(() => _showPasteInput = !_showPasteInput),
                    icon: const Icon(Icons.notes_rounded, size: 18),
                    label: Text(_showPasteInput ? '收合貼上收據文字' : '貼上收據文字'),
                  ),
                  if (_showPasteInput) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _pasteController,
                      maxLines: 6,
                      decoration: const InputDecoration(
                        labelText: '收據文字內容',
                        hintText: '貼上或輸入收據全文（系統會自動遮罩卡號、八達通與電話）',
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: _scanning ? null : _scanPastedText,
                      child: const Text('解析收據文字'),
                    ),
                  ],
                  if (_scanning) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          if (_preview != null)
            accountsAsync.when(
              data: (accounts) => categoriesAsync.when(
                data: (allCats) {
                  final expenseCats = allCats
                      .where((c) => c.categoryType == CategoryType.expense.value)
                      .toList(growable: false);
                  return _buildReviewSection(
                    context,
                    _preview!,
                    accounts,
                    expenseCats,
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Text('載入分類失敗：$err'),
              ),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Text('載入帳戶失敗：$err'),
            ),
        ],
      );

    if (widget.embedded) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '掃描收據',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: body,
    );
  }

  Widget _buildReviewSection(
    BuildContext context,
    ReceiptScanPreview preview,
    List<AccountSummary> accounts,
    List<Category> expenseCategories,
  ) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;
    final dup = preview.duplicateMatch;

    final effectiveAccount = accounts.where((a) => a.id == _accountId).firstOrNull ??
        accounts.firstOrNull;
    final effectiveAccountId = effectiveAccount?.id;
    final effectiveCategoryId =
        expenseCategories.any((c) => c.id == _categoryId)
            ? _categoryId
            : (expenseCategories.isNotEmpty ? expenseCategories.first.id : null);
    final baseCurrency = ref.watch(defaultCurrencyProvider);
    final groups = ref.watch(groupsProvider).valueOrNull ?? const <SplitGroupSummary>[];
    final effectiveGroupId = groups.any((g) => g.id == _selectedGroupId)
        ? _selectedGroupId
        : (groups.isNotEmpty ? groups.first.id : null);
    final enteredAmount = _tryParseEnteredAmount();
    final convertedBasePreview = (enteredAmount != null && _baseFxRate != null)
        ? convertAmount(enteredAmount, _baseFxRate!)
        : null;
    final convertedAccountPreview = (enteredAmount != null &&
            _accountFxRate != null &&
            effectiveAccount != null)
        ? convertAmount(enteredAmount, _accountFxRate!)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dup != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: brightness == Brightness.dark
                  ? const Color(0xFF451A03)
                  : const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.6),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: Color(0xFFD97706),
                    ),
                    SizedBox(width: 6),
                    Text(
                      '偵測到疑似重複收據',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '已於 ${IsoDateTextConverter.formatIsoDate(dup.occurredOn)} 記錄 ${formatMoney(dup.amount, currency: dup.currency)}（${dup.accountName} · ${dup.note}）',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Parsed Line Items Card or Empty Guidance Banner
        if (preview.items.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '解析品項 (${preview.items.length})',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TextButton(
                        onPressed: _syncAmountFromSelectedItems,
                        child: const Text('套用已選合計'),
                      ),
                    ],
                  ),
                  for (var i = 0; i < preview.items.length; i++) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: _selectedItems.contains(i),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedItems.add(i);
                          } else {
                            _selectedItems.remove(i);
                          }
                          var sum = zeroMoney;
                          for (final idx in _selectedItems) {
                            if (idx >= 0 && idx < preview.items.length) {
                              sum += preview.items[idx].amount;
                            }
                          }
                          _amountController.text = sum > zeroMoney
                              ? formatMoneyString(quantizeMoney(sum))
                              : '0.00';
                        });
                      },
                      title: Text(
                        preview.items[i].quantity > 1
                            ? '${preview.items[i].description} ×${preview.items[i].quantity}'
                            : preview.items[i].description,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      secondary: Text(
                        formatMoney(
                          preview.items[i].amount,
                          currency: preview.currency,
                        ),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: BentoColors.cardBorderColor(brightness),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '未自動切出明細品項，請核對實付總金額或展開下方「PII 遮罩後收據原文」確認辨識結果。',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Expense Confirm Form Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      preview.merchant ?? '確認入帳明細',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (preview.matchedKeyword != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '規則：${preview.matchedKeyword}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.primary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (preview.totalIsEstimated) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: brightness == Brightness.dark
                          ? const Color(0xFF451A03)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.6),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: Color(0xFFD97706),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '未清楚辨識到收據「合計」行，目前已暫以可辨識品項估算，請核對實付總金額。',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    SizedBox(
                      width: 112,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('rec_cur_$_selectedCurrency'),
                        initialValue:
                            supportedCurrencyCodes.contains(_selectedCurrency)
                                ? _selectedCurrency
                                : baseCurrency,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '收據幣別'),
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
                        onChanged: (val) {
                          if (val == null || val == _selectedCurrency) {
                            return;
                          }
                          setState(() {
                            _selectedCurrency = val;
                            _baseFxRate = val == baseCurrency ? oneRate : null;
                            _accountFxRate = null;
                          });
                          _refreshLiveFxRates();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _amountController,
                        onChanged: (_) => setState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: '實付總金額 ($_selectedCurrency)',
                          hintText: '0.00',
                        ),
                      ),
                    ),
                  ],
                ),
                if (_selectedCurrency != baseCurrency) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer
                          .withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: BentoColors.cardBorderColor(brightness),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          convertedBasePreview != null
                              ? '約合 ${formatMoney(convertedBasePreview, currency: baseCurrency)}'
                              : '外幣自動匯率換算',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: colorScheme.onSecondaryContainer,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (_baseFxRate != null)
                          Text(
                            '1 $_selectedCurrency = ${_baseFxRate!} $baseCurrency',
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.onSecondaryContainer
                                  .withValues(alpha: 0.8),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  key: ValueKey('rec_acc_$effectiveAccountId'),
                  initialValue: effectiveAccountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '扣款帳戶'),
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
                      _accountFxRate = null;
                    });
                    _refreshLiveFxRates();
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  key: ValueKey('rec_cat_$effectiveCategoryId'),
                  initialValue: effectiveCategoryId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '支出分類'),
                  items: [
                    for (final cat in expenseCategories)
                      DropdownMenuItem(
                        value: cat.id,
                        child: Text(
                          cat.name,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                  ],
                  onChanged: (val) => setState(() => _categoryId = val),
                ),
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
                      await _refreshLiveFxRates();
                    }
                  },
                  icon: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text(IsoDateTextConverter.formatIsoDate(_occurredOn)),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _noteController,
                  decoration: const InputDecoration(labelText: '交易備註'),
                ),
                if (effectiveAccount != null &&
                    _selectedCurrency != effectiveAccount.currency) ...[
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      '自動換算為帳戶幣別 (${effectiveAccount.currency}) 入帳',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    value: _convertToAccountCurrency,
                    onChanged: (val) =>
                        setState(() => _convertToAccountCurrency = val),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _saving
                      ? null
                      : () => _confirmExpense(accounts, expenseCategories),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    _saving
                        ? '入帳中...'
                        : (_convertToAccountCurrency &&
                                effectiveAccount != null &&
                                _selectedCurrency != effectiveAccount.currency &&
                                convertedAccountPreview != null)
                            ? '確認換算並入帳 (${formatMoney(convertedAccountPreview, currency: effectiveAccount.currency)})'
                            : '確認入帳',
                  ),
                ),
              ],
            ),
          ),
        ),
        if (groups.isNotEmpty && effectiveGroupId != null) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '帶入分帳群組',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '直接把此張收據的外幣金額與日期帶入旅行／日常分帳群組',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('rec_grp_$effectiveGroupId'),
                          initialValue: effectiveGroupId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '選擇群組'),
                          items: [
                            for (final grp in groups)
                              DropdownMenuItem(
                                value: grp.id,
                                child: Text(
                                  '${grp.name} (${grp.currency})',
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                          ],
                          onChanged: (val) =>
                              setState(() => _selectedGroupId = val),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.tonalIcon(
                        onPressed: () => _handoffToGroup(effectiveGroupId),
                        icon: const Icon(Icons.group_add_outlined, size: 18),
                        label: const Text('帶入群組分帳 →'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),

        // Masked Text Preview
        Card(
          child: ExpansionTile(
            key: ValueKey('masked_${preview.maskedText.hashCode}'),
            initiallyExpanded:
                preview.items.isEmpty || preview.totalAmount == null,
            title: const Text(
              '查看 PII 遮罩後收據原文',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    preview.maskedText,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
