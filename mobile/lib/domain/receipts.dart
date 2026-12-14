import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';

import 'money.dart';

const List<(String canonical, List<String> keywords)> _merchantAliases = [
  ('惠康 Wellcome', ['惠康', 'WELLCOME']),
  (
    '百佳 PARKnSHOP',
    ['百佳', 'PARKNSHOP', 'PARK N SHOP', 'TASTE', 'FUSION', 'INTERNATIONAL'],
  ),
  ('7-Eleven', ['7-ELEVEN', '7-11', '7仔']),
  ('OK便利店 Circle K', ['CIRCLE K', 'OK便利店', 'OK 便利店']),
  ('萬寧 Mannings', ['萬寧', 'MANNINGS']),
  ('屈臣氏 Watsons', ['屈臣氏', 'WATSONS']),
  ('DON DON DONKI', ['DON DON DONKI', 'DONKI', '驚安之殿堂']),
  ('AEON', ['AEON', '吉之島', '永旺']),
  ('HKTVmall', ['HKTVMALL', 'HKTV MALL']),
  ("麥當勞 McDonald's", ['麥當勞', 'MCDONALD']),
  ('大家樂', ['大家樂', 'CAFE DE CORAL']),
  ('大快活', ['大快活', 'FAIRWOOD']),
  ('美心', ['美心', 'MAXIM']),
  ('Starbucks', ['STARBUCKS', '星巴克']),
  ('Pacific Coffee', ['PACIFIC COFFEE']),
  ('IKEA', ['IKEA', '宜家家居']),
  ('UNIQLO', ['UNIQLO']),
];

const List<String> _netTotalKeywords = [
  'GRAND TOTAL',
  'NET TOTAL',
  'TOTAL DUE',
  'AMOUNT DUE',
  'AMOUNT PAYABLE',
  'BALANCE DUE',
  'TO PAY',
  'TOTAL TO PAY',
  'CARD TOTAL',
  'PAYABLE',
  '實際應付金額',
  '实际应付金额',
  '實際應付',
  '实际应付',
  '實付金額',
  '实付金额',
  '應付金額',
  '应付金额',
  '應繳金額',
  '应缴金额',
  '實收金額',
  '实收金额',
  '實付',
  '实付',
  '應付',
  '应付',
  '共付',
  '淨額',
  '净额',
  '付金額',
  '付金额',
  'ご請求額',
  'お買上合計',
  'お会計',
  '税込合計',
  'ZU ZAHLEN',
  'GESAMTBETRAG',
  'NET A PAYER',
  'TOTAL TTC',
  'IMPORTE TOTAL',
  'TE BETALEN',
  '결제금액',
  '총결제금액',
];

const List<String> _grossTotalKeywords = [
  'TOTAL AMOUNT',
  'TOTAL-EFT',
  'TOTAAL',
  'TOTAL',
  '總金額',
  '总金额',
  '總額',
  '总额',
  '總計',
  '总计',
  '合計',
  '合计',
  '合 計',
  '合共',
  'SUMME',
  'GESAMT',
  'MONTANT TOTAL',
  'お買上金額',
  '합계',
];

const List<String> _fallbackAmountKeywords = ['金額', '金额'];

const List<String> _totalKeywords = [
  ..._netTotalKeywords,
  ..._grossTotalKeywords,
];

const List<String> _subtotalKeywords = [
  'SUBTOTAL',
  'SUB TOTAL',
  'SUB-TOTAL',
  'SUBTOTAAL',
  '小計',
  '小计',
];

const List<String> _summaryOnlyKeywords = [
  '促銷優惠',
  '促销优惠',
  '促銷',
  '促销',
  '侵惠',
  '優惠',
  '优惠',
  '折扣',
  'DISCOUNT',
  'SAVED',
  '節省',
  '节省',
  '抹零',
  '林零',
  'ROUNDING',
  '四捨五入',
  '四舍五入',
];

const List<String> _taxOnlyKeywords = [
  'TAX',
  'VAT',
  'V.A.T',
  'GST',
  'MWST',
  'UST',
  'TVA',
  'BTW',
  'IVA',
  '消費税',
  '消費稅',
  '内消費税',
  '内消費稅',
  '内税',
  '外税',
  '營業稅',
  '営業税',
  '稅額',
  '부가세',
  '면세',
];

const List<String> _nonTotalExclusions = [
  'CHANGE DUE',
  'CHANGE',
  '找續',
  '找续',
  '找零',
  'CASH',
  '現金',
  '现金',
  'OCTOPUS',
  '八達通',
  '八达通',
  'BALANCE',
  '餘額',
  '余额',
  'VISA',
  'MASTERCARD',
  'MASTER',
  'UNIONPAY',
  '銀聯',
  '银联',
  'AMEX',
  'PAYME',
  'ALIPAY',
  '支付寶',
  '支付宝',
  'WECHAT',
  '微信',
  'FPS',
  '轉數快',
  '转数快',
  'TENDERED',
  'TENDER',
  'SAVED',
  'DISCOUNT',
  '節省',
  '节省',
  '折扣',
  '優惠',
  '优惠',
  '促銷',
  '促销',
  '侵惠',
  'POINTS',
  '積分',
  '积分',
  'QTY',
  '數量',
  '数量',
  'ITEMS',
  '件數',
  '件数',
  'AUTH',
  '授權',
  '授权',
  'TEL',
  'PHONE',
  '電話',
  '电话',
  '电話',
  '電话',
  '抹零',
  '林零',
  'ROUNDING',
  '預付',
  '预付',
  'お預り',
  'お預かり',
  'お釣り',
  'おつり',
  '釣銭',
  'ポイント',
  '残高',
  '悠遊卡',
  '一卡通',
  '點數',
  'RUCKGELD',
  'RÜCKGELD',
  'GEGEBEN',
  'RENDU',
  'PIN BETALING',
  'BETALING',
  'TERUGGAVE',
  '거스름돈',
];

const List<String> _headerSkipKeywords = [
  'RECEIPT',
  'INVOICE',
  'TAX INV',
  'KASSABON',
  'OMSCHRIJVING',
  'WELCOME TO',
  'THANK YOU',
  '謝謝',
  '多謝',
  '收據',
  '收据',
  '發票',
  '发票',
  '日期',
  'DATE',
  'TIME',
  'TEL',
  '電話',
  '电话',
  '电話',
  '電话',
  'SHOP',
  'STORE',
  'ADDR',
  '地址',
  '分店',
];

final RegExp _cardholderRe = RegExp(
  r'^([^\r\n]*?(?:CARDHOLDER(?:\s*NAME)?|持卡人)\s*[:：]?\s*)(.+)$',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _authCodeRe = RegExp(
  r'\b(AUTH(?:\s*CODE)?|APPROVAL(?:\s*CODE)?|授權碼)\s*[:：#]?\s*[A-Z0-9-]{4,12}\b',
  caseSensitive: false,
);

final RegExp _fullCardRe = RegExp(
  r'(?<!\d)(?:\d{4}[ -]?){3}\d{1,7}(?!\d)|(?<!\d)\d{13,19}(?!\d)',
);

final RegExp _maskedCardRe = RegExp(
  r'(?:[*Xx]{4}[ -]?){2,3}\d{4}\b|\b\d{4}[ -](?:[*Xx]{4}[ -]){2}\d{4}\b',
  caseSensitive: false,
);

final RegExp _cardBrandTailRe = RegExp(
  r'^([^\r\n]*?\b(?:VISA|MASTER(?:CARD)?|UNIONPAY|銀聯|AMEX|JCB|CARD\s*NO|卡號)\b[^\r\n]*?)((?:[*Xx]{2,12}[ -]?\d{3,4})|(?:\b\d{4}\s*\*+\s*\d{4}\b))',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _octopusIdRe = RegExp(
  r'^([^\r\n]*?(?:OCTOPUS|八達通)[^\r\n]*?)(?<!\d)(\d{7,10}(?:\s*\(\d\)|-\d)?)(?!\.\d)(?!\d)',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _hkIntlPhoneRe = RegExp(
  r'(?<!\d)\+?852[ -]?\d{4}[ -]?\d{4}(?!\d)',
);

final RegExp _phoneContextLineRe = RegExp(
  r'^([^\r\n]*?(?:TEL|PHONE|MOBILE|CONTACT|[電电][話话]|手[提機机]|[聯联][絡络]|MEMBER|[會会][員员]|YUU|MONEYBACK|易[賞赏][錢钱])[^\r\n]*?)(?<!\d)([2356789]\d{3}[ -]?\d{4})(?!\.\d)(?!\d)',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _phoneNextLineRe = RegExp(
  r'^([^\r\n]*?(?:TEL|PHONE|MOBILE|CONTACT|[電电][話话])[^\r\n]*?[:：]?\s*\n\s*)([2356789]\d{3}[ -]?\d{4})(?!\.\d)(?!\d)',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _memberIdRe = RegExp(
  r'^([^\r\n]*?(?:MEMBER(?:\s*(?:ID|NO\.?))?|[會会][員员](?:編號|编号|號碼|号码|ID)?)\s*[:：#]\s*)([A-Z]{0,4}\d{6,16})(?!\d)',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _refNoRe = RegExp(
  r'(?:RECEIPT\s*NO\.?|INV(?:OICE)?\s*NO\.?|REF(?:ERENCE)?\s*(?:NO\.?)?|收據編號|發票編號|交易編號|單號)\s*[:：#]?\s*([A-Z0-9][A-Z0-9-]{2,28})',
  caseSensitive: false,
  multiLine: true,
);

final RegExp _dateCjkRe = RegExp(
  r'(20\d{2})\s*年\s*(0?[1-9]|1[0-2])\s*月\s*(0?[1-9]|[12]\d|3[01])\s*日',
);
final RegExp _dateYmdRe = RegExp(
  r'(?<!\d)(20\d{2})[-/.]+(0?[1-9]|1[0-2])[-/.]+([12]\d|3[01]|0?[1-9])(?:(?=\d{2}:\d{2}|T\d{2}:\d{2})|(?!\d))',
);
final RegExp _dateDmy4Re = RegExp(
  r'(?<!\d)(0?[1-9]|[12]\d|3[01])[-/.](0?[1-9]|[12]\d|3[01])[-/.](20\d{2})(?:(?=\d{2}:\d{2})|(?!\d))',
);
final RegExp _dateDmy2Re = RegExp(
  r'(?<!\d)(0?[1-9]|[12]\d|3[01])[-/.](0?[1-9]|1[0-2])[-/.](\d{2})(?!\d)',
);
final RegExp _dateDmyCompactRe = RegExp(
  r'(?<!\d)(0[1-9]|[12]\d|3[01])(0[1-9]|1[0-2])(20\d{2})(?=[/\sT]|$)',
);

const String _currencyPrefixPattern =
    r'(?:HK\$|US\$|NT\$|S\$|SG\$|A\$|AU\$|C\$|CA\$|JP¥|CN¥|'
    r'HKD|USD|JPY|CNY|RMB|TWD|NTD|GBP|EUR|SGD|AUD|CAD|KRW|[$¥€£₩])';
const String _currencySuffixPattern =
    r'(?:円|元|원|€|EUR|USD|JPY|HKD|GBP|KRW|TWD|CNY|RMB|SGD|AUD|CAD)';
const String _numWithFracRe = r'-?\d{1,7}(?:[,.]\d{3})*(?:\.\d{1,2}|,\s?\d{2})';
const String _numAnyRe = r'-?\d{1,7}(?:[,.]\d{3})*(?:\.\d{1,2}|,\s?\d{1,2})?';

final RegExp _strictPriceRe = RegExp(
  '(?:$_currencyPrefixPattern[·•\\s]*($_numAnyRe)|($_numWithFracRe)|($_numAnyRe)\\s*$_currencySuffixPattern)\\s*(?:$_currencySuffixPattern)?\\s*\$',
);
final RegExp _looseTotalPriceRe = RegExp(
  '(?:$_currencyPrefixPattern[·•\\s]*)?($_numAnyRe)(?:\\s*$_currencySuffixPattern)?\\s*\$',
);
final RegExp _trailingTaxNoteRe = RegExp(
  r'(?:\s*\((?:[^)]*(?:消費税|消費稅|消费税|税込|税抜|TAX|VAT|GST|INCL)[^)]*)\)|(?<=\d)\s*[A-DT]|(?<=[0-9])\s+[A-DT])\s*$',
  caseSensitive: false,
);
final RegExp _qtyPrefixRe = RegExp(
  r'^\s*(?:(\d{1,2})\s*[xX×*]\s+|[xX×](\d{1,2})\s+)',
);
final RegExp _qtySuffixRe = RegExp(r'(?:\s+[xX×]\s*|\s*×\s*)(\d{1,2})\s*$');
final RegExp _qtyColumnRe = RegExp(r'\s{2,}(\d{1,2})\s*$');
final RegExp _unitPriceSuffixRe = RegExp(
  '\\s*@\\s*(?:$_currencyPrefixPattern)?\\s*\\d{1,7}(?:,\\d{3})*(?:[.,]\\d{1,2})?\\s*\$',
);
final RegExp _standaloneQtyRe = RegExp(
  r'^(?:(\d{1,2})|[xX×*]\s*(\d{1,2})|(\d{1,2})\s*[xX×*])$',
);
final RegExp _pureNumberOrPunctRe = RegExp(r'^[\d\s\-/:.#*()+=]+$');
final RegExp _addressLineRe = RegExp(
  r'(?:號[舖鋪]|号铺|商[場场]|廣[場场]|广场|大[廈厦]|工業大廈|地下|G/F|\b\d+/F\b|\bSHOP\s*[A-Z0-9]|\bUNIT\s*[A-Z0-9]|\bFLOOR\b|\bPLAZA\b|\bMALL\b|\bROAD\b|\bSTREET\b|\bESTATE\b|\d+\s*[樓楼]\s*\d+)',
  caseSensitive: false,
);
final RegExp _decorativeLineRe = RegExp(r'^[\s\-_=*~·•.+#/\\|]+$');
final RegExp _invalidZeroThreeDecRe = RegExp(r'^-?0(?:\.\d{3,})+$');
final RegExp _dotThousandsRe = RegExp(r'^-?[1-9]\d{0,2}(?:\.\d{3})+$');
final RegExp _pluPrefixRe = RegExp(r'^\d{5,}\s+');
final RegExp _negativeDiscountTailRe = RegExp(
  '(?:^|\\s)(?:-\\s*(?:$_currencyPrefixPattern[·•\\s]*)?|(?:$_currencyPrefixPattern[·•\\s]*)?-)(\\d{1,5}(?:,\\d{3})*(?:[.,]\\d{1,2})?)(?:\\s*$_currencySuffixPattern)?\\s*\$',
);
final RegExp _cjkCharRe = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]');

const List<String> _paymentFooterCjk = [
  '八達通',
  '現金',
  '找續',
  '找零',
  '餘額',
  '銀聯',
  '支付寶',
  '微信',
  '轉數快',
  '實收',
  '實付',
];
final RegExp _paymentFooterAsciiRe = RegExp(
  r'(?:\bOCTOPUS\b|\bVISA\b|\bMASTERCARD\b|\bUNIONPAY\b|\bAMEX\b|\bPAYME\b|\bALIPAY\b|\bWECHAT\b|\bFPS\b|\bCASH\b|\bCHANGE(?:\s+DUE)?\b|\bRECEIVED\b|\bCO-BRAND\b|\bBALANCE\b)',
  caseSensitive: false,
);

const Map<String, String> _cjkSimpToTradMap = {
  '总': '總',
  '额': '額',
  '计': '計',
  '实': '實',
  '应': '應',
  '净': '淨',
  '销': '銷',
  '优': '優',
  '节': '節',
  '续': '續',
  '现': '現',
  '达': '達',
  '余': '餘',
  '银': '銀',
  '联': '聯',
  '宝': '寶',
  '转': '轉',
  '数': '數',
  '积': '積',
  '权': '權',
  '电': '電',
  '话': '話',
  '据': '據',
  '发': '發',
  '预': '預',
  '缴': '繳',
  '舍': '捨',
  '统': '統',
  '机': '機',
  '湾': '灣',
  '圆': '圓',
  '领': '領',
  '书': '書',
  '税': '稅',
  '购': '購',
  '买': '買',
  '币': '幣',
  '韩': '韓',
};

class ReceiptLineItem {
  const ReceiptLineItem({
    required this.description,
    required this.amount,
    this.quantity = 1,
  });

  final String description;
  final Decimal amount;
  final int quantity;
}

class ParsedReceipt {
  const ParsedReceipt({
    required this.merchant,
    required this.occurredOn,
    required this.totalAmount,
    required this.currency,
    required this.items,
    required this.referenceNo,
    required this.maskedText,
    required this.fingerprint,
    required this.suggestedNote,
    this.totalIsEstimated = false,
  });

  final String? merchant;
  final DateTime? occurredOn;
  final Decimal? totalAmount;
  final String currency;
  final List<ReceiptLineItem> items;
  final String? referenceNo;
  final String maskedText;
  final String? fingerprint;
  final String suggestedNote;
  final bool totalIsEstimated;
}

String _normalizeNfkc(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000 ||
        rune == 0x00A0 ||
        (rune >= 0x2000 && rune <= 0x200A)) {
      buffer.write(' ');
    } else if (rune == 0xFFE5) {
      buffer.write('\u00A5');
    } else if (rune == 0xFFE0) {
      buffer.write('\u00A2');
    } else if (rune == 0xFFE1) {
      buffer.write('\u00A3');
    } else if (rune == 0xFE63) {
      buffer.write('-');
    } else if (rune == 0x2026) {
      buffer.write('...');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

String _normalizeTextPreserveLines(List<String> rawLines) {
  final joined = rawLines.join('\n');
  final normalized =
      _normalizeNfkc(joined).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = [
    for (final line in normalized.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  return lines.join('\n');
}

/// Redact sensitive PII (card numbers, Octopus IDs, phones, auth codes, holder names).
String maskReceiptPii(String text) {
  if (text.isEmpty) {
    return '';
  }

  var masked = text;
  masked = masked.replaceAllMapped(
    _cardholderRe,
    (m) => '${m.group(1)}****',
  );
  masked = masked.replaceAllMapped(
    _authCodeRe,
    (m) => '${m.group(1)}: ****',
  );
  masked = masked.replaceAllMapped(
    _cardBrandTailRe,
    (m) => '${m.group(1)}****',
  );
  masked = masked.replaceAll(_fullCardRe, '****');
  masked = masked.replaceAll(_maskedCardRe, '****');
  masked = masked.replaceAllMapped(
    _octopusIdRe,
    (m) => '${m.group(1)}****',
  );
  masked = masked.replaceAllMapped(
    _memberIdRe,
    (m) => '${m.group(1)}****',
  );
  masked = masked.replaceAll(_hkIntlPhoneRe, '****');
  masked = masked.replaceAllMapped(
    _phoneNextLineRe,
    (m) => '${m.group(1)}****',
  );
  for (var i = 0; i < 2; i++) {
    masked = masked.replaceAllMapped(
      _phoneContextLineRe,
      (m) => '${m.group(1)}****',
    );
  }
  return masked;
}

String _normalizeFingerprintPart(String? value) {
  if (value == null || value.isEmpty) {
    return '';
  }
  final nfkc = _normalizeNfkc(value).trim().toLowerCase();
  return nfkc.replaceAll(RegExp(r'[\s\-_.,:;/\x27"!?@#$%^&*()]+'), '');
}

String _formatIsoDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Compute a deterministic SHA-256 Receipt Fingerprint without retaining raw receipt data.
String? computeReceiptFingerprint({
  required String? merchant,
  required DateTime? occurredOn,
  required Decimal? totalAmount,
  String? referenceNo,
}) {
  if (totalAmount == null) {
    return null;
  }
  final qAmount = quantizeMoney(totalAmount);
  final normMerchant = _normalizeFingerprintPart(merchant);
  final normDate = occurredOn != null ? _formatIsoDate(occurredOn) : '';
  final normRef = _normalizeFingerprintPart(referenceNo);
  final canonical =
      'v1|$normMerchant|$normDate|${formatMoneyString(qAmount)}|$normRef';
  return sha256.convert(utf8.encode(canonical)).toString();
}

(String?, int?) _detectMerchantWithIndex(List<String> lines) {
  final upperLimit = math.min(8, lines.length);
  final upperLines = [
    for (var i = 0; i < upperLimit; i++) lines[i].toUpperCase(),
  ];
  for (final (canonical, keywords) in _merchantAliases) {
    for (var idx = 0; idx < upperLines.length; idx++) {
      final lineUpper = upperLines[idx];
      if (keywords.any((kw) => lineUpper.contains(kw))) {
        return (canonical, idx);
      }
    }
  }

  final fallbackLimit = math.min(5, lines.length);
  for (var idx = 0; idx < fallbackLimit; idx++) {
    final line = lines[idx];
    final upper = line.toUpperCase();
    if (line.contains('****') ||
        _decorativeLineRe.hasMatch(line) ||
        _pureNumberOrPunctRe.hasMatch(line) ||
        _pluPrefixRe.hasMatch(line) ||
        _negativeDiscountTailRe.hasMatch(line)) {
      continue;
    }
    if (_addressLineRe.hasMatch(line)) {
      continue;
    }
    if (_containsAny(upper, _headerSkipKeywords)) {
      continue;
    }
    if (_strictPriceRe.hasMatch(line)) {
      continue;
    }
    if (line.length >= 2) {
      return (line.length > 80 ? line.substring(0, 80) : line, idx);
    }
  }
  return (null, null);
}

DateTime? _tryDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  final candidate = DateTime(year, month, day);
  if (candidate.year == year &&
      candidate.month == month &&
      candidate.day == day) {
    return candidate;
  }
  return null;
}

DateTime? _extractDate(List<String> lines) {
  for (final line in lines) {
    for (final m in _dateCjkRe.allMatches(line)) {
      final d = _tryDate(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
      );
      if (d != null) {
        return d;
      }
    }
    for (final m in _dateYmdRe.allMatches(line)) {
      final d = _tryDate(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
      );
      if (d != null) {
        return d;
      }
    }
    for (final m in _dateDmy4Re.allMatches(line)) {
      final first = int.parse(m.group(1)!);
      final second = int.parse(m.group(2)!);
      final year = int.parse(m.group(3)!);
      if (second <= 12) {
        final d = _tryDate(year, second, first);
        if (d != null) {
          return d;
        }
      }
      if (first <= 12) {
        final d = _tryDate(year, first, second);
        if (d != null) {
          return d;
        }
      }
    }
    for (final m in _dateDmy2Re.allMatches(line)) {
      final d = _tryDate(
        2000 + int.parse(m.group(3)!),
        int.parse(m.group(2)!),
        int.parse(m.group(1)!),
      );
      if (d != null) {
        return d;
      }
    }
    for (final m in _dateDmyCompactRe.allMatches(line)) {
      final d = _tryDate(
        int.parse(m.group(3)!),
        int.parse(m.group(2)!),
        int.parse(m.group(1)!),
      );
      if (d != null) {
        return d;
      }
    }
  }
  return null;
}

String? _extractReferenceNo(List<String> lines) {
  for (final line in lines) {
    final match = _refNoRe.firstMatch(line);
    if (match != null) {
      final candidate = match.group(1)!.trim();
      if (!candidate.contains('****')) {
        return candidate;
      }
    }
  }
  return null;
}

final RegExp _euDecimalCommaRe = RegExp(
  r'^-?\d{1,3}(?:\.\d{3})*,\d{1,2}$|^-?\d+,\d{1,2}$',
);

String? _normalizeDecimalToken(String rawNum) {
  final compact = rawNum.replaceAll(RegExp(r'\s+'), '');
  if (_invalidZeroThreeDecRe.hasMatch(compact)) {
    return null;
  }
  if (_dotThousandsRe.hasMatch(compact)) {
    return compact.replaceAll('.', '');
  }
  if (_euDecimalCommaRe.hasMatch(compact)) {
    return compact.replaceAll('.', '').replaceAll(',', '.');
  }
  return compact.replaceAll(',', '');
}

String _stripTrailingTaxNoise(String line) {
  return line.replaceFirst(_trailingTaxNoteRe, '').trim();
}

(Decimal, String)? _parseTrailingAmount(
  String line, {
  required bool allowLooseInteger,
}) {
  final cleaned = _stripTrailingTaxNoise(line);
  final pattern = allowLooseInteger ? _looseTotalPriceRe : _strictPriceRe;
  final match = pattern.firstMatch(cleaned);
  if (match == null) {
    return null;
  }
  String? rawNum;
  for (var i = 1; i <= match.groupCount; i++) {
    final grp = match.group(i);
    if (grp != null) {
      rawNum = grp;
      break;
    }
  }
  if (rawNum == null) {
    return null;
  }
  final normalizedNum = _normalizeDecimalToken(rawNum);
  if (normalizedNum == null) {
    return null;
  }
  final Decimal dec;
  try {
    dec = quantizeMoney(normalizedNum);
  } on Object {
    return null;
  }
  final prefix = cleaned.substring(0, match.start).trim();
  return (dec, prefix);
}

String _translateSimpToTrad(String text) {
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    buffer.write(_cjkSimpToTradMap[ch] ?? ch);
  }
  return buffer.toString();
}

bool _containsAny(String upperLine, List<String> keywords) {
  final normalized = _translateSimpToTrad(upperLine);
  return keywords.any(
    (kw) => normalized.contains(kw) || upperLine.contains(kw),
  );
}

const List<String> _euEurCues = [
  'MWST',
  'SUMME',
  'GESAMTBETRAG',
  'RUCKGELD',
  'RÜCKGELD',
  'KASSENBON',
  'ZAHLUNG',
  'NETTO',
  'BRUTTO',
  'TVA',
  'TOTAL TTC',
  'NET A PAYER',
  'EURO',
  'KASSABON',
  'BTW',
  'PIN BETALING',
  'TERUGGAVE',
  'REPUBLIC OF IRELAND',
  'DUBLIN',
  'WIEN',
  'BERLIN',
  'PARIS',
  'AMSTERDAM',
  'ROTTERDAM',
];
const List<String> _jpCues = [
  '円',
  '税込',
  '消費税',
  '消費稅',
  '内税',
  '外税',
  'お預り',
  'お預かり',
  'お釣り',
  'おつり',
  '釣銭',
  '領収書',
  '領収年月日',
  'レシート',
  '株式会社',
];
const List<String> _twCues = [
  '統一發票',
  '統一超商',
  '電子發票證明聯',
  '新台幣',
  '新臺幣',
  '載具',
  '悠遊卡',
  '一卡通',
  '台北市',
  '臺北市',
  '新北市',
];
const List<String> _cnCues = [
  '人民幣',
  '微信支付',
  '電子發票',
  '發票代碼',
  '實付金額',
];
const List<String> _hkCues = [
  '八達通',
  'OCTOPUS',
  '轉數快',
  'PAYME',
  '香港',
  'HONG KONG',
  '九龍',
  '新界',
];
const List<String> _krCues = ['원', '합계', '결제금액', '부가세'];
const List<String> _usCuesCompact = [
  'SALESTAX',
  'STATETAX',
  'LOCALTAX',
  'CITYTAX',
  'COUNTYTAX',
  'MEALSTAX',
  'FOODTAX',
  'USMCDONALD',
  'MCDVOICE',
  'UNITEDSTATES',
  'TRADERJOE',
  'WALMART',
  'WHOLEFOODS',
  'WALGREENS',
  'CVSPHARMACY',
  'COSTCOWHOLESALE',
  'CHIPOTLE',
  'IN-N-OUT',
  'CHICK-FIL-A',
  'HOMEDEPOT',
  'DOLLARTREE',
];
final RegExp _usTaxRateRe = RegExp(
  r'\bTAX\s*\d*\s*\(\s*\d+(?:\.\d+)?%\s*\)',
);
final RegExp _usStateZipRe = RegExp(
  r'\b(?:AL|AK|AZ|AR|CA|CO|CT|DE|FL|GA|HI|ID|IL|IN|IA|KS|KY|LA|ME|MD|MA|MI|MN|MS|MO|MT|NE|NV|NH|NJ|NM|NY|NC|ND|OH|OK|OR|PA|RI|SC|SD|TN|TX|UT|VT|VA|WA|WV|WI|WY|DC)\s*,?\s*\d{5}(?:-\d{4})?\b',
);
final RegExp _nonUsTaxMarkerRe = RegExp(r'\b(?:VAT|GST|HST|PST)\b');
final RegExp _usMdyDateRe = RegExp(
  r'(?:^|\D)(?:0?[1-9]|1[0-2])/(?:1[3-9]|2\d|3[01])/(?:19|20)\d{2}(?:\D|$)',
);

String detectReceiptCurrency(
  List<String> lines, {
  String defaultCurrency = 'HKD',
}) {
  final trimmedFallback = defaultCurrency.trim().toUpperCase();
  final fallback = trimmedFallback.isEmpty ? 'HKD' : trimmedFallback;
  if (lines.isEmpty) {
    return fallback;
  }

  final joined = lines.join('\n');
  final upper = joined.toUpperCase();
  final compactUpper = upper.replaceAll(RegExp(r'\s+'), '');

  final explicitChecks = <(String, String)>[
    ('HKD', r'HK\$|\bHKD\b'),
    ('USD', r'US\$|USD\$|\bUSD\b'),
    ('TWD', r'NT\$|\bTWD\b|\bNTD\b'),
    ('SGD', r'SG?\$|\bSGD\b'),
    ('AUD', r'AU?\$|\bAUD\b'),
    ('CAD', r'CA?\$|\bCAD\b'),
    ('EUR', r'€|\bEUR\b'),
    ('GBP', r'£|\bGBP\b'),
    ('KRW', r'₩|\bKRW\b'),
    ('JPY', r'JP¥|\bJPY\b'),
    ('CNY', r'CN¥|\bCNY\b|\bRMB\b'),
  ];
  for (final (code, pat) in explicitChecks) {
    if (RegExp(pat).hasMatch(upper)) {
      return code;
    }
  }

  final hasJp = _containsAny(upper, _jpCues);
  final hasCn = _containsAny(upper, _cnCues);
  if (joined.contains('¥')) {
    if (hasJp) {
      return 'JPY';
    }
    if (hasCn) {
      return 'CNY';
    }
    if (RegExp(r'¥\s*\d+(?:,\d{3})*(?:\s|$|[（(])').hasMatch(joined)) {
      return 'JPY';
    }
    return 'CNY';
  }

  if (hasJp) {
    return 'JPY';
  }
  if (_containsAny(upper, _twCues)) {
    return 'TWD';
  }
  if (_containsAny(upper, _krCues)) {
    return 'KRW';
  }
  if (_containsAny(upper, _euEurCues)) {
    return 'EUR';
  }
  if (RegExp(r'\bVAT\b').hasMatch(upper) &&
      const [
        'UNITED KINGDOM',
        'LONDON',
        'POUND',
        'TESCO',
        'SAINSBURY',
        'WAITROSE',
      ].any((kw) => upper.contains(kw))) {
    return 'GBP';
  }
  if (_containsAny(upper, _hkCues)) {
    return 'HKD';
  }
  if (!_nonUsTaxMarkerRe.hasMatch(upper)) {
    if (_usTaxRateRe.hasMatch(upper) || _usStateZipRe.hasMatch(upper)) {
      return 'USD';
    }
    if (_usCuesCompact.any((kw) => compactUpper.contains(kw))) {
      return 'USD';
    }
    if (!_cjkCharRe.hasMatch(joined)) {
      if (RegExp(r'\bTAX(?:\s*\d+)?\b').hasMatch(upper) &&
          (compactUpper.contains('SUBTOTAL') ||
              compactUpper.contains('TOTAL'))) {
        return 'USD';
      }
      if (_usMdyDateRe.hasMatch(upper)) {
        return 'USD';
      }
    }
  }
  if (hasCn) {
    return 'CNY';
  }
  return fallback;
}

bool _isPaymentFooterLine(String line) {
  return _containsAny(line.toUpperCase(), _paymentFooterCjk) ||
      _paymentFooterAsciiRe.hasMatch(line);
}

int? _findFirstPaymentIdx(List<String> lines) {
  var seenPricedLine = false;
  for (var idx = 0; idx < lines.length; idx++) {
    final line = lines[idx];
    if (seenPricedLine && _isPaymentFooterLine(line)) {
      return idx;
    }
    final parsed = _parseTrailingAmount(line, allowLooseInteger: false);
    if (parsed != null && parsed.$1 > zeroMoney) {
      seenPricedLine = true;
    }
  }
  return null;
}

Decimal? _extractPaymentAmount(List<String> lines, int? paymentIdx) {
  if (paymentIdx == null) {
    return null;
  }
  final parsed = _parseTrailingAmount(
    lines[paymentIdx],
    allowLooseInteger: true,
  );
  if (parsed != null && parsed.$1 > zeroMoney) {
    return parsed.$1;
  }
  if (paymentIdx + 1 < lines.length) {
    final nextParsed = _parseTrailingAmount(
      lines[paymentIdx + 1],
      allowLooseInteger: false,
    );
    if (nextParsed != null &&
        nextParsed.$1 > zeroMoney &&
        nextParsed.$2.isEmpty) {
      return nextParsed.$1;
    }
  }
  return null;
}

bool _hasTotalKeyword(String upperLine) =>
    _containsAny(upperLine, _totalKeywords);

(Decimal, int)? _findTotalByKeywords(
  List<String> lines,
  List<String> keywords, {
  required bool excludeSubtotals,
  bool allowTaxNote = false,
}) {
  for (var idx = lines.length - 1; idx >= 0; idx--) {
    final upper = lines[idx].toUpperCase();
    if (!_containsAny(upper, keywords)) {
      continue;
    }
    if (excludeSubtotals && _containsAny(upper, _subtotalKeywords)) {
      continue;
    }
    if (_containsAny(upper, _nonTotalExclusions)) {
      continue;
    }
    if (!allowTaxNote &&
        _containsAny(upper, _taxOnlyKeywords) &&
        !_hasTotalKeyword(upper)) {
      continue;
    }

    final parsed = _parseTrailingAmount(lines[idx], allowLooseInteger: true);
    if (parsed != null && parsed.$1 > zeroMoney) {
      return (parsed.$1, idx);
    }

    if (idx + 1 < lines.length) {
      final nextUpper = lines[idx + 1].toUpperCase();
      if (!_containsAny(nextUpper, _nonTotalExclusions) &&
          !(_containsAny(nextUpper, _taxOnlyKeywords) &&
              !_hasTotalKeyword(nextUpper))) {
        final nextParsed = _parseTrailingAmount(
          lines[idx + 1],
          allowLooseInteger: false,
        );
        if (nextParsed != null &&
            nextParsed.$1 > zeroMoney &&
            nextParsed.$2.isEmpty) {
          return (nextParsed.$1, idx);
        }
      }
    }
  }
  return null;
}

int _resolveSummaryBoundary(List<String> lines, int totalIdx) {
  var boundary = totalIdx;
  final minIdx = math.max(0, totalIdx - 6);
  const summaryKeywords = [
    ..._totalKeywords,
    ..._subtotalKeywords,
    ..._summaryOnlyKeywords,
    ..._taxOnlyKeywords,
    ..._nonTotalExclusions,
  ];

  for (var idx = totalIdx - 1; idx >= minIdx; idx--) {
    final line = lines[idx];
    if (_decorativeLineRe.hasMatch(line)) {
      return idx;
    }
    final upper = line.toUpperCase();
    if (_containsAny(upper, summaryKeywords)) {
      boundary = idx;
      continue;
    }
    final trailing = _parseTrailingAmount(line, allowLooseInteger: false);
    if (trailing != null && trailing.$1 < zeroMoney) {
      boundary = idx;
      continue;
    }
    break;
  }
  return boundary;
}

(Decimal?, int) _extractTotalAndBoundary(List<String> lines) {
  final netMatch = _findTotalByKeywords(
    lines,
    _netTotalKeywords,
    excludeSubtotals: true,
  );
  if (netMatch != null) {
    return (netMatch.$1, _resolveSummaryBoundary(lines, netMatch.$2));
  }

  final grossMatch = _findTotalByKeywords(
    lines,
    _grossTotalKeywords,
    excludeSubtotals: true,
  );
  if (grossMatch != null) {
    final grossAmount = grossMatch.$1;
    final grossIdx = grossMatch.$2;
    final tailAmounts = <Decimal>[];
    final tailEnd = math.min(lines.length, grossIdx + 7);
    for (var i = grossIdx + 1; i < tailEnd; i++) {
      final parsedTail =
          _parseTrailingAmount(lines[i], allowLooseInteger: false);
      if (parsedTail != null) {
        tailAmounts.add(parsedTail.$1);
      }
    }
    final discounts = [for (final a in tailAmounts) if (a < zeroMoney) a];
    final positives = [for (final a in tailAmounts) if (a > zeroMoney) a];
    for (final disc in discounts) {
      final reconciled = quantizeMoney(grossAmount + disc);
      if (reconciled > zeroMoney && positives.contains(reconciled)) {
        return (reconciled, _resolveSummaryBoundary(lines, grossIdx));
      }
    }
    return (grossAmount, _resolveSummaryBoundary(lines, grossIdx));
  }

  final subMatch = _findTotalByKeywords(
    lines,
    _subtotalKeywords,
    excludeSubtotals: false,
  );
  if (subMatch != null) {
    return (subMatch.$1, _resolveSummaryBoundary(lines, subMatch.$2));
  }

  final fallbackAmtMatch = _findTotalByKeywords(
    lines,
    _fallbackAmountKeywords,
    excludeSubtotals: true,
    allowTaxNote: true,
  );
  if (fallbackAmtMatch != null) {
    return (
      fallbackAmtMatch.$1,
      _resolveSummaryBoundary(lines, fallbackAmtMatch.$2),
    );
  }

  final firstPaymentIdx = _findFirstPaymentIdx(lines);
  final searchEnd = firstPaymentIdx ?? lines.length;
  final payAmt = _extractPaymentAmount(lines, firstPaymentIdx);

  int? divIdx;
  for (var idx = searchEnd - 1; idx >= 1; idx--) {
    if (_decorativeLineRe.hasMatch(lines[idx])) {
      divIdx = idx;
      break;
    }
  }

  if (divIdx != null) {
    final prePos = <Decimal>[];
    final preAll = <Decimal>[];
    for (var i = 0; i < divIdx; i++) {
      final parsedPre = _parseTrailingAmount(
        lines[i],
        allowLooseInteger: false,
      );
      if (parsedPre != null) {
        preAll.add(parsedPre.$1);
        if (parsedPre.$1 > zeroMoney) {
          prePos.add(parsedPre.$1);
        }
      }
    }

    final section = lines.sublist(divIdx + 1, searchEnd);
    final secAll = <Decimal>[];
    final secPos = <Decimal>[];
    final secNeg = <Decimal>[];
    for (final secLine in section) {
      final parsedSec = _parseTrailingAmount(
        secLine,
        allowLooseInteger: false,
      );
      if (parsedSec != null) {
        secAll.add(parsedSec.$1);
        if (parsedSec.$1 > zeroMoney) {
          secPos.add(parsedSec.$1);
        } else if (parsedSec.$1 < zeroMoney) {
          secNeg.add(parsedSec.$1);
        }
      }
    }

    if (prePos.isNotEmpty) {
      if (firstPaymentIdx != null && secAll.isEmpty) {
        return (null, divIdx);
      }

      var preSumRaw = zeroMoney;
      for (final amt in prePos) {
        preSumRaw += amt;
      }
      final preSum = quantizeMoney(preSumRaw);

      var preNetRaw = zeroMoney;
      for (final amt in preAll) {
        preNetRaw += amt;
      }
      final preNetSum = quantizeMoney(preNetRaw);

      if (secPos.length == 1 && section.length <= 4) {
        final cand = secPos[0];
        if (cand == preSum ||
            (preNetSum > zeroMoney && cand == preNetSum) ||
            (payAmt != null && cand == payAmt)) {
          return (cand, divIdx);
        }
      } else if (secPos.length == 2 && secNeg.isNotEmpty && section.length <= 5) {
        final gross = secPos[0];
        final net = secPos[1];
        final matchesDiscount = secNeg.any(
          (d) => quantizeMoney(gross + d) == net,
        );
        if (matchesDiscount && (gross == preSum || payAmt == net)) {
          return (net, divIdx);
        }
      }
    }
  }

  return (null, searchEnd);
}

bool _isNonItemContinuationLine(String line) {
  if (line.contains('****')) {
    return true;
  }
  if (_pureNumberOrPunctRe.hasMatch(line)) {
    return true;
  }
  if (_addressLineRe.hasMatch(line)) {
    return true;
  }
  if (_refNoRe.hasMatch(line)) {
    return true;
  }
  return _dateCjkRe.hasMatch(line) ||
      _dateYmdRe.hasMatch(line) ||
      _dateDmy4Re.hasMatch(line) ||
      _dateDmy2Re.hasMatch(line) ||
      _dateDmyCompactRe.hasMatch(line);
}

bool _isAsciiAlnum(int codeUnit) {
  return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);
}

String _joinWrappedDesc(List<String> parts) {
  var merged = '';
  for (final rawPart in parts) {
    final part = rawPart.trim();
    if (part.isEmpty) {
      continue;
    }
    if (merged.isEmpty) {
      merged = part;
    } else if (_isAsciiAlnum(merged.codeUnitAt(merged.length - 1)) &&
        _isAsciiAlnum(part.codeUnitAt(0))) {
      merged = '$merged $part';
    } else {
      merged = '$merged$part';
    }
  }
  return merged;
}

String _stripChars(String text, String chars) {
  var start = 0;
  var end = text.length;
  while (start < end && chars.contains(text[start])) {
    start++;
  }
  while (end > start && chars.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

List<ReceiptLineItem> _extractItems(
  List<String> lines,
  int boundaryIdx, {
  int? merchantLineIdx,
}) {
  final items = <ReceiptLineItem>[];
  var pendingDescParts = <String>[];
  const excludedKeywords = [
    ..._nonTotalExclusions,
    ..._taxOnlyKeywords,
    ..._totalKeywords,
    ..._subtotalKeywords,
    ..._summaryOnlyKeywords,
  ];

  for (var idx = 0; idx < boundaryIdx; idx++) {
    final line = lines[idx];
    final upper = line.toUpperCase();
    if (idx == merchantLineIdx ||
        _decorativeLineRe.hasMatch(line) ||
        _containsAny(upper, excludedKeywords) ||
        _containsAny(upper, _headerSkipKeywords)) {
      pendingDescParts.clear();
      continue;
    }

    final parsed = _parseTrailingAmount(line, allowLooseInteger: false);
    if (parsed == null) {
      if (_isNonItemContinuationLine(line)) {
        pendingDescParts.clear();
        continue;
      }
      final chunk = _stripChars(
        line.replaceAll(RegExp(r'\s+'), ' '),
        ' -*·:',
      );
      if (chunk.isNotEmpty) {
        pendingDescParts.add(chunk);
        if (pendingDescParts.length > 2) {
          pendingDescParts =
              pendingDescParts.sublist(pendingDescParts.length - 2);
        }
      }
      continue;
    }

    final prefixParts = List<String>.of(pendingDescParts);
    pendingDescParts.clear();
    final amount = parsed.$1;
    final rawDesc = parsed.$2;
    if (amount <= zeroMoney || (rawDesc.isEmpty && prefixParts.isEmpty)) {
      continue;
    }

    var qty = 1;
    var desc = rawDesc.replaceFirst(_unitPriceSuffixRe, '').trim();
    final subQty = (prefixParts.isEmpty && desc.isNotEmpty)
        ? _standaloneQtyRe.firstMatch(desc)
        : null;
    if (subQty != null) {
      final qtyRaw = subQty.group(1) ?? subQty.group(2) ?? subQty.group(3)!;
      final unitQty = math.max(1, int.parse(qtyRaw));
      if (items.isNotEmpty &&
          items.last.quantity == 1 &&
          quantizeMoney(amount * Decimal.fromInt(unitQty)) ==
              items.last.amount) {
        final prev = items.last;
        items[items.length - 1] = ReceiptLineItem(
          description: prev.description,
          amount: prev.amount,
          quantity: unitQty,
        );
      }
      continue;
    }
    final standaloneQty = (prefixParts.isNotEmpty && desc.isNotEmpty)
        ? _standaloneQtyRe.firstMatch(desc)
        : null;

    if (standaloneQty != null) {
      final qtyRaw = standaloneQty.group(1) ??
          standaloneQty.group(2) ??
          standaloneQty.group(3)!;
      qty = math.max(1, int.parse(qtyRaw));
      desc = '';
    } else {
      final prefixMatch = _qtyPrefixRe.firstMatch(desc);
      if (prefixMatch != null) {
        final qtyRaw = prefixMatch.group(1) ?? prefixMatch.group(2)!;
        qty = math.max(1, int.parse(qtyRaw));
        desc = desc.substring(prefixMatch.end).trim();
      } else {
        final suffixMatch = _qtySuffixRe.firstMatch(desc);
        if (suffixMatch != null) {
          qty = math.max(1, int.parse(suffixMatch.group(1)!));
          desc = desc.substring(0, suffixMatch.start).trim();
        } else {
          final colMatch = _qtyColumnRe.firstMatch(desc);
          if (colMatch != null) {
            qty = math.max(1, int.parse(colMatch.group(1)!));
            desc = desc.substring(0, colMatch.start).trim();
          }
        }
      }
    }

    var fullDesc = _joinWrappedDesc([...prefixParts, desc]);
    fullDesc = _stripChars(
      fullDesc.replaceAll(RegExp(r'\s+'), ' '),
      ' -*·:',
    );
    if (fullDesc.isEmpty || fullDesc == '****') {
      continue;
    }
    if (fullDesc.length > 100) {
      fullDesc = fullDesc.substring(0, 100);
    }
    items.add(ReceiptLineItem(description: fullDesc, amount: amount, quantity: qty));
  }
  return items;
}

String _buildSuggestedNote(String? merchant, List<ReceiptLineItem> items) {
  if (items.isEmpty) {
    final fallback = merchant ?? '掃描收據支出';
    return fallback.length > 200 ? fallback.substring(0, 200) : fallback;
  }
  final previewNames = items.take(2).map((e) => e.description).join('、');
  final suffix = items.length > 2 ? '等 ${items.length} 項' : '';
  final note = merchant != null && merchant.isNotEmpty
      ? '$merchant - $previewNames$suffix'
      : '$previewNames$suffix';
  return note.length > 200 ? note.substring(0, 200) : note;
}

const List<String> _discountSkipKeywords = [
  ..._headerSkipKeywords,
  ..._taxOnlyKeywords,
  'BALANCE',
  '餘額',
  '余额',
  'CHANGE',
  '找續',
  '找零',
  'RUCKGELD',
  'RÜCKGELD',
  'お釣り',
  'おつり',
  '釣銭',
  'TENDER',
];

Decimal _sumPreBoundaryDiscounts(List<String> lines, int boundaryIdx) {
  final datePatterns = [
    _dateCjkRe,
    _dateYmdRe,
    _dateDmy4Re,
    _dateDmy2Re,
    _dateDmyCompactRe,
  ];
  var totalDisc = zeroMoney;
  final limit = math.min(boundaryIdx, lines.length);
  for (var i = 0; i < limit; i++) {
    final line = lines[i];
    if (line.contains('****') || _decorativeLineRe.hasMatch(line)) {
      continue;
    }
    if (_addressLineRe.hasMatch(line) || _refNoRe.hasMatch(line)) {
      continue;
    }
    if (datePatterns.any((p) => p.hasMatch(line))) {
      continue;
    }
    if (_containsAny(line.toUpperCase(), _discountSkipKeywords)) {
      continue;
    }
    final match = _negativeDiscountTailRe.firstMatch(line);
    if (match == null) {
      continue;
    }
    final normalizedNum = _normalizeDecimalToken(match.group(1)!);
    if (normalizedNum == null) {
      continue;
    }
    try {
      final amt = quantizeMoney(normalizedNum);
      if (amt > zeroMoney && amt < Decimal.fromInt(100000)) {
        totalDisc -= amt;
      }
    } on Object {
      continue;
    }
  }
  return quantizeMoney(totalDisc);
}

/// Parse OCR lines or pasted receipt text into a PII-masked, Decimal-exact [ParsedReceipt].
ParsedReceipt parseReceiptText(
  Object rawText, {
  String currency = 'HKD',
}) {
  final cleanedCurrency =
      currency.trim().isEmpty ? 'HKD' : currency.trim().toUpperCase();
  final List<String> rawLines;
  if (rawText is String) {
    rawLines = [rawText];
  } else if (rawText is List<String>) {
    rawLines = rawText;
  } else {
    throw ArgumentError('rawText must be String or List<String>.');
  }

  final normalized = _normalizeTextPreserveLines(rawLines);
  final maskedText = maskReceiptPii(normalized);

  final lines = [
    for (final line in maskedText.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) {
    return ParsedReceipt(
      merchant: null,
      occurredOn: null,
      totalAmount: null,
      currency: cleanedCurrency,
      items: const [],
      referenceNo: null,
      maskedText: '',
      fingerprint: null,
      suggestedNote: '掃描收據支出',
    );
  }

  final detectedCurrency = detectReceiptCurrency(
    lines,
    defaultCurrency: cleanedCurrency,
  );
  final (merchant, merchantLineIdx) = _detectMerchantWithIndex(lines);
  final occurredOn = _extractDate(lines);
  final referenceNo = _extractReferenceNo(lines);
  var (totalAmount, boundaryIdx) = _extractTotalAndBoundary(lines);
  var items = _extractItems(
    lines,
    boundaryIdx,
    merchantLineIdx: merchantLineIdx,
  );

  final discountSum = _sumPreBoundaryDiscounts(lines, boundaryIdx);
  var itemsGrossSum = zeroMoney;
  for (final item in items) {
    itemsGrossSum += item.amount;
  }
  itemsGrossSum = quantizeMoney(itemsGrossSum);
  final itemsNetCandidate = quantizeMoney(itemsGrossSum + discountSum);
  final itemsNetSum =
      itemsNetCandidate > zeroMoney ? itemsNetCandidate : itemsGrossSum;

  if (totalAmount != null) {
    if ((detectedCurrency == 'JPY' || detectedCurrency == 'KRW') &&
        totalAmount < Decimal.one) {
      totalAmount = null;
    } else if (items.length >= 2 && itemsNetSum > zeroMoney) {
      var maxItem = items.first.amount;
      for (final item in items.skip(1)) {
        if (item.amount > maxItem) {
          maxItem = item.amount;
        }
      }
      final halfNet = quantizeMoney(itemsNetSum * Decimal.parse('0.50'));
      if (totalAmount < maxItem && totalAmount < halfNet) {
        totalAmount = null;
      }
    }
  }

  if (totalAmount == null && items.length >= 2) {
    var prevSumRaw = zeroMoney;
    for (var i = 0; i < items.length - 1; i++) {
      prevSumRaw += items[i].amount;
    }
    final prevSum = quantizeMoney(prevSumRaw);
    final lastItem = items.last;
    final firstPaymentIdx = _findFirstPaymentIdx(lines);
    final payAmt = _extractPaymentAmount(lines, firstPaymentIdx);
    if (lastItem.amount == prevSum &&
        ((payAmt != null && payAmt == lastItem.amount) ||
            (items.length >= 3 && lastItem.description.length <= 4))) {
      totalAmount = lastItem.amount;
      items = items.sublist(0, items.length - 1);
    }
  }

  var totalIsEstimated = false;
  if (totalAmount == null && items.isNotEmpty) {
    var updatedGross = zeroMoney;
    for (final item in items) {
      updatedGross += item.amount;
    }
    updatedGross = quantizeMoney(updatedGross);
    final candidateNet = quantizeMoney(updatedGross + discountSum);
    totalAmount = candidateNet > zeroMoney ? candidateNet : updatedGross;
    totalIsEstimated = true;
  }

  final fingerprint = computeReceiptFingerprint(
    merchant: merchant,
    occurredOn: occurredOn,
    totalAmount: totalAmount,
    referenceNo: referenceNo,
  );
  final suggestedNote = _buildSuggestedNote(merchant, items);

  return ParsedReceipt(
    merchant: merchant,
    occurredOn: occurredOn,
    totalAmount: totalAmount,
    currency: detectedCurrency,
    items: items,
    referenceNo: referenceNo,
    maskedText: maskedText,
    fingerprint: fingerprint,
    suggestedNote: suggestedNote,
    totalIsEstimated: totalIsEstimated,
  );
}
