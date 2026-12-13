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
import '../../../services/receipts_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';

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
  int? _accountId;
  int? _categoryId;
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
      final currency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptBoxes(boxes, currency: currency);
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
      final currency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptBoxes(boxes, currency: currency);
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
      final currency = ref.read(defaultCurrencyProvider);
      final preview = await ref
          .read(receiptsServiceProvider)
          .scanReceiptText(_pasteController.text, currency: currency);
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
      _amountController.text = preview.totalAmount != null
          ? formatMoneyString(preview.totalAmount!)
          : '';
      _noteController.text = preview.suggestedNote;
      _accountId = preview.suggestedAccountId;
      _categoryId = preview.suggestedCategoryId;
      _occurredOn = preview.occurredOn;
    });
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
    if (sum > zeroMoney) {
      _amountController.text = formatMoneyString(quantizeMoney(sum));
    }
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
                  child: Text(
                    '本機離線 OCR・影像僅在記憶體辨識，絕不儲存原圖或上傳雲端',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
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

    final effectiveAccountId = accounts.any((a) => a.id == _accountId)
        ? _accountId
        : (accounts.isNotEmpty ? accounts.first.id : null);
    final effectiveCategoryId =
        expenseCategories.any((c) => c.id == _categoryId)
            ? _categoryId
            : (expenseCategories.isNotEmpty ? expenseCategories.first.id : null);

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
                TextField(
                  controller: _amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: '實付總金額 (${preview.currency})',
                    hintText: '0.00',
                  ),
                ),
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
                  onChanged: (val) => setState(() => _accountId = val),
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
                  child: Text(_saving ? '入帳中...' : '確認入帳'),
                ),
              ],
            ),
          ),
        ),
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
