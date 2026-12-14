import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/ocr_grouping.dart';
import '../domain/receipts.dart';
import 'fx_service.dart';
import 'merchant_rules_service.dart';
import 'transactions_service.dart';

class DuplicateMatchView {
  const DuplicateMatchView({
    required this.transactionId,
    required this.occurredOn,
    required this.amount,
    required this.currency,
    required this.note,
    required this.accountName,
  });

  final int transactionId;
  final DateTime occurredOn;
  final Decimal amount;
  final String currency;
  final String note;
  final String accountName;
}

class ReceiptScanPreview {
  const ReceiptScanPreview({
    required this.merchant,
    required this.occurredOn,
    required this.totalAmount,
    required this.currency,
    required this.items,
    required this.referenceNo,
    required this.maskedText,
    required this.fingerprint,
    required this.suggestedNote,
    required this.suggestedAccountId,
    required this.suggestedCategoryId,
    required this.suggestedCategoryName,
    required this.matchedKeyword,
    required this.duplicateMatch,
    this.baseCurrency = 'HKD',
    this.fxRate,
    this.convertedBaseAmount,
    this.totalIsEstimated = false,
  });

  final String? merchant;
  final DateTime occurredOn;
  final Decimal? totalAmount;
  final String currency;
  final List<ReceiptLineItem> items;
  final String? referenceNo;
  final String maskedText;
  final String? fingerprint;
  final String suggestedNote;
  final int? suggestedAccountId;
  final int? suggestedCategoryId;
  final String? suggestedCategoryName;
  final String? matchedKeyword;
  final DuplicateMatchView? duplicateMatch;
  final String baseCurrency;
  final Decimal? fxRate;
  final Decimal? convertedBaseAmount;
  final bool totalIsEstimated;
}

class ReceiptsService {
  ReceiptsService(
    this._db,
    this._rulesService,
    this._transactionsService,
    this._fxService,
  );

  final AppDatabase _db;
  final MerchantRulesService _rulesService;
  final TransactionsService _transactionsService;
  final FxService _fxService;

  Future<ReceiptScanPreview> scanReceiptBoxes(
    List<OcrBox> boxes, {
    String currency = 'HKD',
    String baseCurrency = 'HKD',
  }) async {
    final lines = groupOcrBoxesIntoLines(boxes);
    if (lines.isEmpty) {
      throw const ValidationError('未能從圖片辨識出清晰文字，請重新拍攝或改用貼上文字模式。');
    }
    return scanReceiptText(
      lines,
      currency: currency,
      baseCurrency: baseCurrency,
    );
  }

  Future<ReceiptScanPreview> scanReceiptText(
    Object rawText, {
    String currency = 'HKD',
    String baseCurrency = 'HKD',
  }) async {
    final parsed = parseReceiptText(rawText, currency: currency);
    if (parsed.maskedText.trim().isEmpty) {
      throw const ValidationError('收據內容不可為空。');
    }

    final normBase = normalizeCurrency(baseCurrency);
    final now = DateTime.now();
    final fallbackDate = DateTime(now.year, now.month, now.day);
    final resolvedDate = parsed.occurredOn ?? fallbackDate;

    Decimal? fxRate;
    if (parsed.currency == normBase) {
      fxRate = oneRate;
    } else {
      try {
        await _fxService.seedDefaultExchangeRates(baseCurrency: normBase);
        fxRate = await _fxService.resolveRate(
          fromCurrency: parsed.currency,
          toCurrency: normBase,
          asOfDate: resolvedDate,
        );
      } on DomainError {
        fxRate = null;
      }
    }

    final totalAmt = parsed.totalAmount;
    final convertedBaseAmount = (totalAmt != null && fxRate != null)
        ? convertAmount(totalAmt, fxRate)
        : null;

    final (catId, catName, matchedKw) =
        await _rulesService.suggestCategoryForReceipt(
      merchant: parsed.merchant,
      text: parsed.maskedText,
    );

    final matchingAccount = await (_db.select(_db.accounts)
          ..where(
            (t) =>
                t.isArchived.equals(false) & t.currency.equals(parsed.currency),
          )
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.isDefault),
            (t) => drift.OrderingTerm.asc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();

    final defaultAccount = matchingAccount ??
        await (_db.select(_db.accounts)
              ..where((t) => t.isArchived.equals(false))
              ..orderBy([
                (t) => drift.OrderingTerm.desc(t.isDefault),
                (t) => drift.OrderingTerm.asc(t.id),
              ])
              ..limit(1))
            .getSingleOrNull();

    final duplicate = await _findDuplicateMatch(parsed.fingerprint);

    return ReceiptScanPreview(
      merchant: parsed.merchant,
      occurredOn: resolvedDate,
      totalAmount: totalAmt,
      currency: parsed.currency,
      items: parsed.items,
      referenceNo: parsed.referenceNo,
      maskedText: parsed.maskedText,
      fingerprint: parsed.fingerprint,
      suggestedNote: parsed.suggestedNote,
      suggestedAccountId: defaultAccount?.id,
      suggestedCategoryId: catId,
      suggestedCategoryName: catName,
      matchedKeyword: matchedKw,
      duplicateMatch: duplicate,
      baseCurrency: normBase,
      fxRate: fxRate,
      convertedBaseAmount: convertedBaseAmount,
      totalIsEstimated: parsed.totalIsEstimated,
    );
  }

  Future<TransactionView> confirmReceiptExpense({
    required int accountId,
    required int categoryId,
    required Decimal amount,
    DateTime? occurredOn,
    String note = '',
    String? receiptFingerprint,
    String? receiptCurrency,
    bool convertToAccountCurrency = true,
    String baseCurrency = 'HKD',
  }) async {
    final cleanedFp =
        receiptFingerprint != null && receiptFingerprint.trim().isNotEmpty
            ? receiptFingerprint.trim()
            : null;
    if (cleanedFp != null && cleanedFp.length > 64) {
      throw const ValidationError('收據指紋格式無效。');
    }

    final normBase = normalizeCurrency(baseCurrency);
    final qAmount = quantizeMoney(amount);
    var finalAmount = qAmount;
    var finalNote = note.trim();

    if (receiptCurrency != null &&
        receiptCurrency.trim().isNotEmpty &&
        convertToAccountCurrency) {
      final normRecCur = normalizeCurrency(receiptCurrency);
      final account = await (_db.select(_db.accounts)
            ..where((t) => t.id.equals(accountId)))
          .getSingleOrNull();
      if (account != null && normRecCur != account.currency) {
        await _fxService.seedDefaultExchangeRates(baseCurrency: normBase);
        final rate = await _fxService.resolveRate(
          fromCurrency: normRecCur,
          toCurrency: account.currency,
          asOfDate: occurredOn,
        );
        finalAmount = convertAmount(qAmount, rate);
        if (!finalNote.toUpperCase().contains(normRecCur)) {
          final suffix = ' (${formatMoney(qAmount, currency: normRecCur)})';
          if (finalNote.isNotEmpty) {
            final maxBaseLen = (200 - suffix.length).clamp(0, 200);
            finalNote = '${finalNote.substring(0, finalNote.length < maxBaseLen ? finalNote.length : maxBaseLen).trimRight()}$suffix';
          } else {
            final trimmedSuffix = suffix.trimLeft();
            finalNote = trimmedSuffix.length > 200
                ? trimmedSuffix.substring(0, 200)
                : trimmedSuffix;
          }
        }
      }
    }

    return _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: accountId,
      categoryId: categoryId,
      amount: finalAmount,
      occurredOn: occurredOn,
      note: finalNote,
      receiptFingerprint: cleanedFp,
      baseCurrency: normBase,
    );
  }

  Future<DuplicateMatchView?> _findDuplicateMatch(String? fingerprint) async {
    if (fingerprint == null || fingerprint.isEmpty) {
      return null;
    }
    final existing = await (_db.select(_db.transactions)
          ..where((t) => t.receiptFingerprint.equals(fingerprint))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.occurredOn),
            (t) => drift.OrderingTerm.desc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();
    if (existing == null) {
      return null;
    }
    final account = await (_db.select(_db.accounts)
          ..where((t) => t.id.equals(existing.accountId)))
        .getSingleOrNull();
    return DuplicateMatchView(
      transactionId: existing.id,
      occurredOn: existing.occurredOn,
      amount: existing.amount,
      currency: existing.currency,
      note: existing.note,
      accountName: account?.name ?? '',
    );
  }
}
