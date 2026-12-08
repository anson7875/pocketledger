import 'package:decimal/decimal.dart';

import 'enums.dart';
import 'errors.dart';
import 'money.dart';

final RegExp _amountRegex = RegExp(
  r'^(?<sign>[+-])?(?:HK\$|\$)?(?<num>(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)$',
  caseSensitive: false,
);

class ParsedQuickEntry {
  const ParsedQuickEntry({
    required this.transactionType,
    required this.amount,
    required this.note,
    required this.categoryName,
    required this.accountName,
  });

  final TransactionType transactionType;
  final Decimal amount;
  final String note;
  final String? categoryName;
  final String? accountName;
}

/// Parse shorthand such as `'晚餐 240 #餐飲 @現金'` or `'+薪水 18000 #薪資 @銀行'`.
ParsedQuickEntry parseQuickEntryText(String rawText) {
  var cleaned = rawText.trim();
  if (cleaned.isEmpty) {
    throw const ValidationError('請輸入記帳內容（例如：晚餐 240 #餐飲 @現金）。');
  }

  var txType = TransactionType.expense;
  if (cleaned.startsWith('+')) {
    txType = TransactionType.income;
    cleaned = cleaned.substring(1).trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('找不到有效金額，請輸入金額（例如：+薪水 18000 #薪資）。');
    }
  }

  final tokens = cleaned.split(RegExp(r'\s+'));
  Decimal? amount;
  String? categoryName;
  String? accountName;
  final noteTokens = <String>[];

  for (final token in tokens) {
    if (token.startsWith('#')) {
      final tag = token.substring(1).trim();
      if (tag.isEmpty) {
        throw const ValidationError('分類標籤 # 後方不可為空。');
      }
      if (categoryName != null) {
        throw const ValidationError('單筆快捷記帳只能指定一個 #分類。');
      }
      categoryName = tag;
      continue;
    }

    if (token.startsWith('@')) {
      final acct = token.substring(1).trim();
      if (acct.isEmpty) {
        throw const ValidationError('帳戶標籤 @ 後方不可為空。');
      }
      if (accountName != null) {
        throw const ValidationError('單筆快捷記帳只能指定一個 @帳戶。');
      }
      accountName = acct;
      continue;
    }

    final match = _amountRegex.firstMatch(token);
    if (match != null) {
      if (amount != null) {
        throw const ValidationError('偵測到多個金額，請保留單一金額數值。');
      }
      final sign = match.namedGroup('sign');
      if (sign == '+') {
        txType = TransactionType.income;
      } else if (sign == '-') {
        throw const ValidationError('金額必須大於 0。');
      }
      final numericText = match.namedGroup('num')!.replaceAll(',', '');
      final parsedAmount = quantizeMoney(numericText);
      if (parsedAmount <= zeroMoney) {
        throw const ValidationError('金額必須大於 0。');
      }
      amount = parsedAmount;
      continue;
    }

    noteTokens.add(token);
  }

  if (amount == null) {
    throw const ValidationError('找不到有效金額，請輸入金額（例如：晚餐 240 #餐飲）。');
  }

  final note = noteTokens.join(' ').trim();
  if (note.length > 200) {
    throw const ValidationError('備註不可超過 200 個字元。');
  }

  return ParsedQuickEntry(
    transactionType: txType,
    amount: amount,
    note: note,
    categoryName: categoryName,
    accountName: accountName,
  );
}
