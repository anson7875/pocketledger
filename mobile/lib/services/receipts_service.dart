import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/ocr_grouping.dart';
import '../domain/receipts.dart';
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
}

class ReceiptsService {
  ReceiptsService(
    this._db,
    this._rulesService,
    this._transactionsService,
  );

  final AppDatabase _db;
  final MerchantRulesService _rulesService;
  final TransactionsService _transactionsService;

  Future<ReceiptScanPreview> scanReceiptBoxes(
    List<OcrBox> boxes, {
    String currency = 'HKD',
  }) async {
    final lines = groupOcrBoxesIntoLines(boxes);
    if (lines.isEmpty) {
      throw const ValidationError('未能從圖片辨識出清晰文字，請重新拍攝或改用貼上文字模式。');
    }
    return scanReceiptText(lines, currency: currency);
  }

  Future<ReceiptScanPreview> scanReceiptText(
    Object rawText, {
    String currency = 'HKD',
  }) async {
    final parsed = parseReceiptText(rawText, currency: currency);
    if (parsed.maskedText.trim().isEmpty) {
      throw const ValidationError('收據內容不可為空。');
    }

    final (catId, catName, matchedKw) =
        await _rulesService.suggestCategoryForReceipt(
      merchant: parsed.merchant,
      text: parsed.maskedText,
    );

    final defaultAccount = await (_db.select(_db.accounts)
          ..where((t) => t.isArchived.equals(false))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.isDefault),
            (t) => drift.OrderingTerm.asc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();

    final duplicate = await _findDuplicateMatch(parsed.fingerprint);
    final now = DateTime.now();
    final fallbackDate = DateTime(now.year, now.month, now.day);

    return ReceiptScanPreview(
      merchant: parsed.merchant,
      occurredOn: parsed.occurredOn ?? fallbackDate,
      totalAmount: parsed.totalAmount,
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
    );
  }

  Future<TransactionView> confirmReceiptExpense({
    required int accountId,
    required int categoryId,
    required Decimal amount,
    DateTime? occurredOn,
    String note = '',
    String? receiptFingerprint,
    String baseCurrency = 'HKD',
  }) async {
    final cleanedFp =
        receiptFingerprint != null && receiptFingerprint.trim().isNotEmpty
            ? receiptFingerprint.trim()
            : null;
    if (cleanedFp != null && cleanedFp.length > 64) {
      throw const ValidationError('收據指紋格式無效。');
    }

    return _transactionsService.createTransaction(
      transactionType: TransactionType.expense,
      accountId: accountId,
      categoryId: categoryId,
      amount: amount,
      occurredOn: occurredOn,
      note: note,
      receiptFingerprint: cleanedFp,
      baseCurrency: baseCurrency,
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
