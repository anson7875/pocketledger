import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/db/converters.dart';
import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/fx_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';

class FxCalculatorScreen extends ConsumerStatefulWidget {
  const FxCalculatorScreen({super.key});

  @override
  ConsumerState<FxCalculatorScreen> createState() => _FxCalculatorScreenState();
}

class _FxCalculatorScreenState extends ConsumerState<FxCalculatorScreen> {
  final TextEditingController _amountController =
      TextEditingController(text: '100');

  late String _fromCurrency;
  List<CurrencyConversionItem> _conversions = const [];
  FxRateMeta? _meta;
  FxAutoRefreshResult? _refreshResult;
  String? _calcError;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _fromCurrency = ref.read(defaultCurrencyProvider);
    unawaited(_loadConversionsAndMeta());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_refreshRates(force: true));
      }
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String _sanitizeAmountText(String raw) {
    final onlyAllowed = raw.replaceAll(RegExp(r'[^0-9.,]'), '').replaceAll(',', '');
    final dotIndex = onlyAllowed.indexOf('.');
    if (dotIndex == -1) {
      return onlyAllowed;
    }
    final head = onlyAllowed.substring(0, dotIndex + 1);
    final tail = onlyAllowed.substring(dotIndex + 1).replaceAll('.', '');
    return '$head$tail';
  }

  Future<void> _loadConversionsAndMeta() async {
    final baseCurrency = ref.read(defaultCurrencyProvider);
    final fxService = ref.read(fxServiceProvider);
    final meta = await fxService.getLatestFxMeta(toCurrency: baseCurrency);

    final rawText = _amountController.text.trim();
    if (rawText.isEmpty || rawText == '.') {
      if (!mounted) {
        return;
      }
      setState(() {
        _meta = meta;
        _conversions = const [];
        _calcError = null;
      });
      return;
    }

    try {
      final parsedAmount = quantizeMoney(rawText);
      final items = await fxService.convertToAllCurrencies(
        amount: parsedAmount,
        fromCurrency: _fromCurrency,
        baseCurrency: baseCurrency,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _meta = meta;
        _conversions = items;
        _calcError = null;
      });
    } on DomainError catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _meta = meta;
        _conversions = const [];
        _calcError = exc.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _meta = meta;
        _conversions = const [];
        _calcError = '請輸入有效金額以即時換算。';
      });
    }
  }

  Future<void> _refreshRates({required bool force}) async {
    if (_refreshing) {
      return;
    }
    setState(() => _refreshing = true);
    try {
      final result = await triggerFxRefresh(ref, force: force);
      if (!mounted) {
        return;
      }
      setState(() {
        _refreshResult = result;
      });
      await _loadConversionsAndMeta();
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  void _onAmountChanged(String value) {
    final cleaned = _sanitizeAmountText(value);
    if (cleaned != value) {
      _amountController.value = TextEditingValue(
        text: cleaned,
        selection: TextSelection.collapsed(offset: cleaned.length),
      );
    }
    unawaited(_loadConversionsAndMeta());
  }

  void _setPresetAmount(String preset) {
    _amountController.value = TextEditingValue(
      text: preset,
      selection: TextSelection.collapsed(offset: preset.length),
    );
    unawaited(_loadConversionsAndMeta());
  }

  void _clearAmount() {
    _amountController.clear();
    unawaited(_loadConversionsAndMeta());
  }

  void _selectSourceCurrency(String code) {
    setState(() => _fromCurrency = code);
    unawaited(_loadConversionsAndMeta());
  }

  Future<void> _showManualRateDialog(CurrencyConversionItem item) async {
    final rateController = TextEditingController(
      text: formatRateString(item.rate),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('手動設定匯率 ($_fromCurrency → ${item.currency})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '1 $_fromCurrency = ? ${item.currency}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: rateController,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: '自訂匯率（最多 6 位小數）',
                hintText: '例：7.780000',
              ),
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
            child: const Text('儲存匯率'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      rateController.dispose();
      return;
    }

    try {
      final fxService = ref.read(fxServiceProvider);
      final qRate = quantizeRate(rateController.text);
      await fxService.upsertExchangeRate(
        fromCurrency: _fromCurrency,
        toCurrency: item.currency,
        rate: qRate,
        source: 'manual',
      );
      bumpLedgerRevision(ref);
      await _loadConversionsAndMeta();
      if (mounted) {
        showAppSnackBar(
          context,
          '已更新手動匯率：1 $_fromCurrency = ${formatRateString(qRate)} ${item.currency}',
        );
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } on Object {
      if (mounted) {
        showAppSnackBar(context, '匯率必須為大於 0 的有效數值。', isError: true);
      }
    } finally {
      rateController.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '匯率計算機',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _refreshRates(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // Live / Offline Status Pill Row (no redundant refresh button)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: _buildStatusPill(brightness, colorScheme),
                ),
                const SizedBox(width: 8),
                if (_refreshing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '更新中…',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    '下拉更新即時匯率',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),

            // Gradient Bento Hero Input Card
            Container(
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
                border: brightness == Brightness.dark
                    ? Border.all(
                        color:
                            BentoColors.darkEmeraldDeep.withValues(alpha: 0.25),
                      )
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _fromCurrency,
                            dropdownColor: brightness == Brightness.dark
                                ? BentoColors.darkSurface
                                : BentoColors.lightSurface,
                            iconEnabledColor: Colors.white,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                            selectedItemBuilder: (context) => [
                              for (final (_, label) in supportedCurrencies)
                                Center(
                                  child: Text(
                                    label,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                            items: [
                              for (final (code, label) in supportedCurrencies)
                                DropdownMenuItem(
                                  value: code,
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      color: colorScheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                _selectSourceCurrency(val);
                              }
                            },
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _clearAmount,
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.15),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          '清除',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '輸入金額',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _amountController,
                    onChanged: _onAmountChanged,
                    textAlign: TextAlign.right,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    cursorColor: BentoColors.darkEmerald,
                    decoration: InputDecoration(
                      hintText: '0.00',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: BentoColors.darkEmerald,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (raw, label) in const [
                        ('100', '100'),
                        ('500', '500'),
                        ('1000', '1,000'),
                        ('10000', '10,000'),
                      ])
                        ActionChip(
                          label: Text(
                            label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: brightness == Brightness.dark
                                  ? Colors.white
                                  : BentoColors.lightTextPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          color: WidgetStatePropertyAll(
                            brightness == Brightness.dark
                                ? BentoColors.darkSurfaceElevated
                                : BentoColors.lightSurface,
                          ),
                          surfaceTintColor: Colors.transparent,
                          side: BorderSide(
                            color: brightness == Brightness.dark
                                ? Colors.white.withValues(alpha: 0.22)
                                : BentoColors.lightBorder,
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _setPresetAmount(raw),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (_calcError != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: brightness == Brightness.dark
                      ? BentoColors.darkExpenseSoft
                      : BentoColors.lightExpenseSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _calcError!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: BentoColors.expenseColor(brightness),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Multi-Currency Conversion Results Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '換算結果',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '點貨幣切換基準 · 點筆手動改率',
                          style: TextStyle(
                            fontSize: 11,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_conversions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Center(
                          child: Text(
                            '請輸入有效金額以即時換算其他貨幣。',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < _conversions.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            color: BentoColors.cardBorderColor(brightness),
                          ),
                        _ConversionRow(
                          fromCurrency: _fromCurrency,
                          item: _conversions[i],
                          onSelect: () =>
                              _selectSourceCurrency(_conversions[i].currency),
                          onEditRate: () =>
                              _showManualRateDialog(_conversions[i]),
                        ),
                      ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusPill(Brightness brightness, ColorScheme colorScheme) {
    final status = _refreshResult?.status;
    final source = _refreshResult?.latestSource ?? _meta?.latestSource;
    final dateObj = _refreshResult?.latestAsOfDate ?? _meta?.latestAsOfDate;
    final dateStr = dateObj != null
        ? ' · ${IsoDateTextConverter.formatIsoDate(dateObj)}'
        : '';

    final String text;
    final Color bg;
    final Color fg;
    final Color dot;

    if (status == 'offline_fallback') {
      text = '離線快取匯率$dateStr';
      bg = brightness == Brightness.dark
          ? const Color(0xFF451A03)
          : const Color(0xFFFEF3C7);
      fg = brightness == Brightness.dark
          ? const Color(0xFFFCD34D)
          : const Color(0xFF92400E);
      dot = const Color(0xFFF59E0B);
    } else if (status == 'updated' ||
        status == 'fresh' ||
        source == 'api') {
      text = '即時匯率$dateStr';
      bg = brightness == Brightness.dark
          ? const Color(0xFF064E3B)
          : BentoColors.lightEmeraldSoft;
      fg = brightness == Brightness.dark
          ? BentoColors.darkEmerald
          : BentoColors.lightEmerald;
      dot = BentoColors.incomeColor(brightness);
    } else if (source == 'manual') {
      text = '手動匯率$dateStr';
      bg = colorScheme.surface;
      fg = colorScheme.onSurfaceVariant;
      dot = colorScheme.primary;
    } else {
      text = '內建離線匯率$dateStr';
      bg = colorScheme.surface;
      fg = colorScheme.onSurfaceVariant;
      dot = colorScheme.outline;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: BentoColors.cardBorderColor(brightness)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversionRow extends StatelessWidget {
  const _ConversionRow({
    required this.fromCurrency,
    required this.item,
    required this.onSelect,
    required this.onEditRate,
  });

  final String fromCurrency;
  final CurrencyConversionItem item;
  final VoidCallback onSelect;
  final VoidCallback onEditRate;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onSelect,
      onLongPress: onEditRate,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: brightness == Brightness.dark
                    ? BentoColors.darkChrome
                    : BentoColors.lightScaffold,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: BentoColors.cardBorderColor(brightness),
                ),
              ),
              child: Text(
                item.currency,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: brightness == Brightness.dark
                      ? BentoColors.darkEmerald
                      : BentoColors.lightTextPrimary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.nameZh,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '1 $fromCurrency = ${formatRateString(item.rate)} ${item.currency}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              formatMoney(item.convertedAmount, currency: item.currency),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 16),
              tooltip: '手動設定 ${item.currency} 匯率',
              color: colorScheme.onSurfaceVariant,
              visualDensity: VisualDensity.compact,
              onPressed: onEditRate,
            ),
          ],
        ),
      ),
    );
  }
}
