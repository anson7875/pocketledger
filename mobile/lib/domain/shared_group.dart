import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:decimal/decimal.dart';

import '../data/db/converters.dart';
import 'enums.dart';
import 'errors.dart';
import 'fx.dart';
import 'money.dart';
import 'settlements.dart';

final Random _secureRandom = Random.secure();

/// Generate a RFC-4122 random UUID v4 string without requiring external UUID packages.
String generateUuidV4() {
  final bytes = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    bytes[i] = _secureRandom.nextInt(256);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hexByte(int b) => b.toRadixString(16).padLeft(2, '0');
  final h = [for (final b in bytes) hexByte(b)].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
}

class ParsedShareUrl {
  const ParsedShareUrl({
    required this.serverBaseUrl,
    required this.shareId,
    required this.encryptionKey,
    required this.canonicalShareUrl,
  });

  final String serverBaseUrl;
  final String shareId;
  final String encryptionKey;
  final String canonicalShareUrl;
}

class EncryptedCipherPayload {
  const EncryptedCipherPayload({
    required this.ciphertextBase64Url,
    required this.ivBase64Url,
  });

  final String ciphertextBase64Url;
  final String ivBase64Url;
}

/// Zero-knowledge AES-256-GCM encryption/decryption helper matching Web Crypto API byte layout.
abstract final class SharedGroupCrypto {
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static const int _gcmTagBytes = 16;

  static String encodeBase64UrlNoPad(List<int> bytes) {
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static Uint8List decodeBase64Url(String raw) {
    final trimmed = raw.trim().replaceAll('-', '+').replaceAll('_', '/');
    if (trimmed.isEmpty) {
      throw const ValidationError('Base64URL 金鑰或密文不可為空。');
    }
    final padLen = (4 - (trimmed.length % 4)) % 4;
    try {
      return Uint8List.fromList(base64Decode('$trimmed${'=' * padLen}'));
    } on FormatException {
      throw const ValidationError('Base64URL 格式無效。');
    }
  }

  static String generateEncryptionKey() {
    final bytes = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    return encodeBase64UrlNoPad(bytes);
  }

  static Uint8List _generateIv() {
    final iv = Uint8List(12);
    for (var i = 0; i < 12; i++) {
      iv[i] = _secureRandom.nextInt(256);
    }
    return iv;
  }

  static Future<EncryptedCipherPayload> encryptJson({
    required String keyBase64Url,
    required Map<String, Object?> payload,
    List<int>? deterministicIvForTest,
  }) async {
    final keyBytes = decodeBase64Url(keyBase64Url);
    if (keyBytes.length != 32) {
      throw const ValidationError('AES-256-GCM 金鑰長度必須為 32 bytes。');
    }
    final ivBytes = deterministicIvForTest ?? _generateIv();
    final plainBytes = utf8.encode(jsonEncode(payload));
    final secretBox = await _aesGcm.encrypt(
      plainBytes,
      secretKey: SecretKey(keyBytes),
      nonce: ivBytes,
    );
    final combined = Uint8List(secretBox.cipherText.length + _gcmTagBytes)
      ..setAll(0, secretBox.cipherText)
      ..setAll(secretBox.cipherText.length, secretBox.mac.bytes);
    return EncryptedCipherPayload(
      ciphertextBase64Url: encodeBase64UrlNoPad(combined),
      ivBase64Url: encodeBase64UrlNoPad(ivBytes),
    );
  }

  static Future<Map<String, dynamic>> decryptJson({
    required String keyBase64Url,
    required String ciphertextBase64Url,
    required String ivBase64Url,
  }) async {
    final keyBytes = decodeBase64Url(keyBase64Url);
    final ivBytes = decodeBase64Url(ivBase64Url);
    final combined = decodeBase64Url(ciphertextBase64Url);
    if (keyBytes.length != 32) {
      throw const ValidationError('分享連結的解密金鑰長度無效。');
    }
    if (ivBytes.length != 12) {
      throw const ValidationError('雲端密文 IV 格式無效。');
    }
    if (combined.length < _gcmTagBytes) {
      throw const ValidationError('雲端密文內容不完整。');
    }
    final cipherLen = combined.length - _gcmTagBytes;
    final secretBox = SecretBox(
      combined.sublist(0, cipherLen),
      nonce: ivBytes,
      mac: Mac(combined.sublist(cipherLen)),
    );
    try {
      final clearBytes = await _aesGcm.decrypt(
        secretBox,
        secretKey: SecretKey(keyBytes),
      );
      final decoded = jsonDecode(utf8.decode(clearBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const ValidationError('解密後的群組快照格式無效。');
      }
      return decoded;
    } on ValidationError {
      rethrow;
    } on SecretBoxAuthenticationError {
      throw const ValidationError('無法解密群組資料，連結金鑰可能不完整或已損毀。');
    } on FormatException catch (exc) {
      throw ValidationError('解密後的群組內容無法解析：${exc.message}');
    }
  }

  static String normalizeServerBaseUrl(String rawBaseUrl) {
    final trimmed = rawBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const ValidationError('分享伺服器網址無效，請輸入完整的 http:// 或 https:// 網址。');
    }
    return uri.hasPort
        ? '${uri.scheme}://${uri.host}:${uri.port}${uri.path}'
        : '${uri.scheme}://${uri.host}${uri.path}';
  }

  static String buildShareUrl({
    required String serverBaseUrl,
    required String shareId,
    required String encryptionKey,
  }) {
    final base = normalizeServerBaseUrl(serverBaseUrl);
    return '$base/s/${Uri.encodeComponent(shareId)}#k=${Uri.encodeComponent(encryptionKey)}';
  }

  /// Parse either an HTTPS share link (`/s/<shareId>#k=<key>`) or a `pocketledger://share?url=<encoded>` deep link.
  static ParsedShareUrl parseShareUrl(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const ValidationError('請貼上或掃描有效的唯讀分享連結。');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      throw const ValidationError('連結格式無效，缺少網址協定或金鑰片段。');
    }
    if (uri.scheme.toLowerCase() == 'pocketledger') {
      final wrapped = uri.queryParameters['url'];
      if (wrapped == null || wrapped.trim().isEmpty) {
        throw const ValidationError('PocketLedger 深層連結缺少目標分享網址。');
      }
      return parseShareUrl(wrapped);
    }

    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw const ValidationError('僅支援 http:// 或 https:// 的分帳分享連結。');
    }

    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length < 2 || segments[segments.length - 2] != 's') {
      throw const ValidationError('分享連結路徑格式無效，應為 /s/<分享代碼>#k=<金鑰>。');
    }
    final shareId = segments.last;
    if (!RegExp(r'^[A-Za-z0-9_-]{8,32}$').hasMatch(shareId)) {
      throw const ValidationError('分享連結中的群組代碼無效。');
    }

    final fragParams = Uri.splitQueryString(uri.fragment);
    final key = (fragParams['k'] ?? '').trim();
    if (key.isEmpty || decodeBase64Url(key).length != 32) {
      throw const ValidationError('此連結缺少或含有無效的 #k 解密金鑰。');
    }

    final prefixSegments = segments.sublist(0, segments.length - 2);
    final prefixPath = prefixSegments.isEmpty ? '' : '/${prefixSegments.join('/')}';
    final baseUrl = uri.hasPort
        ? '${uri.scheme}://${uri.host}:${uri.port}$prefixPath'
        : '${uri.scheme}://${uri.host}$prefixPath';

    return ParsedShareUrl(
      serverBaseUrl: baseUrl,
      shareId: shareId,
      encryptionKey: key,
      canonicalShareUrl: buildShareUrl(
        serverBaseUrl: baseUrl,
        shareId: shareId,
        encryptionKey: key,
      ),
    );
  }
}

class SharedMemberSnapshot {
  const SharedMemberSnapshot({
    required this.id,
    required this.name,
    required this.isHost,
  });

  final int id;
  final String name;
  final bool isHost;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'is_host': isHost,
      };
}

class SharedSplitSnapshot {
  const SharedSplitSnapshot({
    required this.memberId,
    required this.shareAmount,
    this.shareWeight,
    this.originalShareAmount,
  });

  final int memberId;
  final Decimal shareAmount;
  final Decimal? shareWeight;
  final Decimal? originalShareAmount;

  Map<String, Object?> toJson() => {
        'member_id': memberId,
        'share_amount': formatMoneyString(shareAmount),
        if (shareWeight != null) 'share_weight': formatMoneyString(shareWeight!),
        if (originalShareAmount != null)
          'original_share_amount': formatMoneyString(originalShareAmount!),
      };
}

class SharedExpenseSnapshot {
  const SharedExpenseSnapshot({
    required this.syncUuid,
    required this.payerMemberId,
    required this.description,
    required this.totalAmount,
    required this.currency,
    this.fxRate,
    this.groupAmount,
    this.originalTotalAmount,
    required this.splitMode,
    required this.roundingMode,
    required this.occurredOn,
    required this.splits,
  });

  final String syncUuid;
  final int payerMemberId;
  final String description;
  final Decimal totalAmount;
  final String currency;
  final Decimal? fxRate;
  final Decimal? groupAmount;
  final Decimal? originalTotalAmount;
  final SplitMode splitMode;
  final RoundingMode roundingMode;
  final DateTime occurredOn;
  final List<SharedSplitSnapshot> splits;

  Decimal get effectiveGroupAmount => groupAmount ?? totalAmount;

  Decimal get effectiveOriginalTotalAmount => originalTotalAmount ?? totalAmount;

  bool isForeignCurrency(String groupCurrency) =>
      normalizeCurrency(currency) != normalizeCurrency(groupCurrency);

  Map<String, Object?> toJson() => {
        'sync_uuid': syncUuid,
        'payer_member_id': payerMemberId,
        'description': description,
        'total_amount': formatMoneyString(effectiveGroupAmount),
        'currency': currency,
        if (fxRate != null) 'fx_rate': formatRateString(fxRate!),
        if (groupAmount != null) 'group_amount': formatMoneyString(groupAmount!),
        if (originalTotalAmount != null)
          'original_total_amount': formatMoneyString(originalTotalAmount!),
        'split_mode': splitMode.value,
        'rounding_mode': roundingMode.value,
        'occurred_on': IsoDateTextConverter.formatIsoDate(occurredOn),
        'splits': [for (final s in splits) s.toJson()],
      };
}

class SharedSettlementSnapshot {
  const SharedSettlementSnapshot({
    required this.fromMemberId,
    required this.toMemberId,
    required this.amount,
    required this.currency,
    required this.settledOn,
    required this.note,
  });

  final int fromMemberId;
  final int toMemberId;
  final Decimal amount;
  final String currency;
  final DateTime settledOn;
  final String note;

  Map<String, Object?> toJson() => {
        'from_member_id': fromMemberId,
        'to_member_id': toMemberId,
        'amount': formatMoneyString(amount),
        'currency': currency,
        'settled_on': IsoDateTextConverter.formatIsoDate(settledOn),
        'note': note,
      };
}

class SharedGroupSnapshot {
  const SharedGroupSnapshot({
    this.snapshotVersion = 1,
    required this.groupName,
    required this.currency,
    required this.members,
    required this.expenses,
    required this.settlements,
  });

  final int snapshotVersion;
  final String groupName;
  final String currency;
  final List<SharedMemberSnapshot> members;
  final List<SharedExpenseSnapshot> expenses;
  final List<SharedSettlementSnapshot> settlements;

  Decimal get totalSpent {
    var sum = zeroMoney;
    for (final exp in expenses) {
      sum += quantizeMoney(exp.effectiveGroupAmount);
    }
    return quantizeMoney(sum);
  }

  List<MemberBalance> computeBalances({int? claimedMemberId}) {
    return calculateNetBalances(
      members: [
        for (final m in members) (m.id, m.name, m.id == claimedMemberId),
      ],
      expenses: [
        for (final exp in expenses)
          SettlementExpenseInput(
            payerMemberId: exp.payerMemberId,
            totalAmount: exp.effectiveGroupAmount,
            splits: [
              for (final sp in exp.splits) (sp.memberId, sp.shareAmount),
            ],
          ),
      ],
      settlements: [
        for (final st in settlements)
          (st.fromMemberId, st.toMemberId, st.amount),
      ],
    );
  }

  List<SuggestedTransfer> computePlan({int? claimedMemberId}) {
    return computeSettlementPlan(
      computeBalances(claimedMemberId: claimedMemberId),
    );
  }

  Map<String, Object?> toJson() => {
        'snapshot_version': snapshotVersion,
        'group_name': groupName,
        'currency': currency,
        'members': [for (final m in members) m.toJson()],
        'expenses': [for (final e in expenses) e.toJson()],
        'settlements': [for (final s in settlements) s.toJson()],
      };

  factory SharedGroupSnapshot.fromJson(Map<String, dynamic> map) {
    final ver = map['snapshot_version'];
    if (ver != 1) {
      throw ValidationError('不支援的群組快照版本：$ver。');
    }
    final groupName = _requireNonEmptyStr(map['group_name'], 'group_name');
    final currency = _requireNonEmptyStr(map['currency'], 'currency');

    final rawMembers = _requireList(map['members'], 'members');
    final members = <SharedMemberSnapshot>[];
    for (final raw in rawMembers) {
      final m = _requireMap(raw, 'members[]');
      members.add(
        SharedMemberSnapshot(
          id: _requireInt(m['id'], 'members[].id'),
          name: _requireNonEmptyStr(m['name'], 'members[].name'),
          isHost: _requireBool(m['is_host'] ?? false, 'members[].is_host'),
        ),
      );
    }

    final rawExpenses = _requireList(map['expenses'], 'expenses');
    final expenses = <SharedExpenseSnapshot>[];
    for (final raw in rawExpenses) {
      final e = _requireMap(raw, 'expenses[]');
      final rawSplits = _requireList(e['splits'], 'expenses[].splits');
      final splits = <SharedSplitSnapshot>[];
      for (final rawSp in rawSplits) {
        final s = _requireMap(rawSp, 'splits[]');
        splits.add(
          SharedSplitSnapshot(
            memberId: _requireInt(s['member_id'], 'splits[].member_id'),
            shareAmount: _requireStrictMoney(
              s['share_amount'],
              'splits[].share_amount',
            ),
            shareWeight: s['share_weight'] == null
                ? null
                : _requireStrictMoney(s['share_weight'], 'splits[].share_weight'),
            originalShareAmount: s['original_share_amount'] == null
                ? null
                : _requireStrictMoney(
                    s['original_share_amount'],
                    'splits[].original_share_amount',
                  ),
          ),
        );
      }
      expenses.add(
        SharedExpenseSnapshot(
          syncUuid: _requireNonEmptyStr(e['sync_uuid'], 'expenses[].sync_uuid'),
          payerMemberId: _requireInt(
            e['payer_member_id'],
            'expenses[].payer_member_id',
          ),
          description: _requireNonEmptyStr(
            e['description'],
            'expenses[].description',
          ),
          totalAmount: _requireStrictMoney(
            e['total_amount'],
            'expenses[].total_amount',
          ),
          currency: _requireNonEmptyStr(
            e['currency'] ?? currency,
            'expenses[].currency',
          ),
          fxRate: e['fx_rate'] == null
              ? null
              : _requireStrictRate(e['fx_rate'], 'expenses[].fx_rate'),
          groupAmount: e['group_amount'] == null
              ? null
              : _requireStrictMoney(
                  e['group_amount'],
                  'expenses[].group_amount',
                ),
          originalTotalAmount: e['original_total_amount'] == null
              ? null
              : _requireStrictMoney(
                  e['original_total_amount'],
                  'expenses[].original_total_amount',
                ),
          splitMode: SplitMode.fromValue(
            _requireNonEmptyStr(e['split_mode'], 'expenses[].split_mode'),
          ),
          roundingMode: RoundingMode.fromValue(
            _requireNonEmptyStr(
              e['rounding_mode'] ?? 'integer',
              'expenses[].rounding_mode',
            ),
          ),
          occurredOn: const IsoDateTextConverter().fromSql(
            _requireNonEmptyStr(e['occurred_on'], 'expenses[].occurred_on'),
          ),
          splits: splits,
        ),
      );
    }

    final rawSettlements = _requireList(
      map['settlements'] ?? const [],
      'settlements',
    );
    final settlements = <SharedSettlementSnapshot>[];
    for (final raw in rawSettlements) {
      final st = _requireMap(raw, 'settlements[]');
      settlements.add(
        SharedSettlementSnapshot(
          fromMemberId: _requireInt(
            st['from_member_id'],
            'settlements[].from_member_id',
          ),
          toMemberId: _requireInt(
            st['to_member_id'],
            'settlements[].to_member_id',
          ),
          amount: _requireStrictMoney(st['amount'], 'settlements[].amount'),
          currency: _requireNonEmptyStr(
            st['currency'] ?? currency,
            'settlements[].currency',
          ),
          settledOn: const IsoDateTextConverter().fromSql(
            _requireNonEmptyStr(st['settled_on'], 'settlements[].settled_on'),
          ),
          note: (st['note'] ?? '').toString(),
        ),
      );
    }

    return SharedGroupSnapshot(
      snapshotVersion: 1,
      groupName: groupName,
      currency: currency,
      members: members,
      expenses: expenses,
      settlements: settlements,
    );
  }

  static List<dynamic> _requireList(Object? value, String label) {
    if (value is! List) {
      throw ValidationError('群組快照欄位「$label」必須為陣列。');
    }
    return value;
  }

  static Map<String, dynamic> _requireMap(Object? value, String label) {
    if (value is! Map<String, dynamic>) {
      throw ValidationError('群組快照欄位「$label」必須為物件。');
    }
    return value;
  }

  static String _requireNonEmptyStr(Object? value, String label) {
    if (value is! String || value.trim().isEmpty) {
      throw ValidationError('群組快照欄位「$label」不可為空。');
    }
    return value.trim();
  }

  static int _requireInt(Object? value, String label) {
    if (value is! int) {
      throw ValidationError('群組快照欄位「$label」必須為整數。');
    }
    return value;
  }

  static bool _requireBool(Object? value, String label) {
    if (value is! bool) {
      throw ValidationError('群組快照欄位「$label」必須為布林值。');
    }
    return value;
  }

  static Decimal _requireStrictMoney(Object? value, String label) {
    if (value == null || value is double || value is bool) {
      throw ValidationError('群組快照欄位「$label」禁止使用浮點數或布林值。');
    }
    if (value is! String && value is! int && value is! Decimal) {
      throw ValidationError('群組快照欄位「$label」金額格式無效。');
    }
    return quantizeMoney(value);
  }

  static Decimal _requireStrictRate(Object? value, String label) {
    if (value == null || value is double || value is bool) {
      throw ValidationError('群組快照欄位「$label」禁止使用浮點數或布林值。');
    }
    if (value is! String && value is! int && value is! Decimal) {
      throw ValidationError('群組快照欄位「$label」匯率格式無效。');
    }
    try {
      return quantizeRate(value);
    } on Object {
      throw ValidationError('群組快照欄位「$label」匯率無法解析。');
    }
  }
}
