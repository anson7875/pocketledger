import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/shared_group.dart';

void main() {
  test('SharedGroupCrypto AES-256-GCM round-trip and tamper rejection',
      () async {
    final snapshot = SharedGroupSnapshot(
      groupName: '東京賞楓行',
      currency: 'HKD',
      members: const [
        SharedMemberSnapshot(id: 1, name: 'Anson', isHost: true),
        SharedMemberSnapshot(id: 2, name: '小明', isHost: false),
      ],
      expenses: [
        SharedExpenseSnapshot(
          syncUuid: 'exp-uuid-001',
          payerMemberId: 1,
          description: '壽司晚餐',
          totalAmount: Decimal.parse('300.00'),
          currency: 'HKD',
          splitMode: SplitMode.equal,
          roundingMode: RoundingMode.integer,
          occurredOn: DateTime(2026, 12, 9),
          splits: [
            SharedSplitSnapshot(
              memberId: 1,
              shareAmount: Decimal.parse('150.00'),
            ),
            SharedSplitSnapshot(
              memberId: 2,
              shareAmount: Decimal.parse('150.00'),
            ),
          ],
        ),
      ],
      settlements: [
        SharedSettlementSnapshot(
          fromMemberId: 2,
          toMemberId: 1,
          amount: Decimal.parse('50.00'),
          currency: 'HKD',
          settledOn: DateTime(2026, 12, 9),
          note: 'PayMe 先轉一部分',
        ),
      ],
    );

    final key = SharedGroupCrypto.generateEncryptionKey();
    final encrypted = await SharedGroupCrypto.encryptJson(
      keyBase64Url: key,
      payload: snapshot.toJson(),
    );

    final decryptedMap = await SharedGroupCrypto.decryptJson(
      keyBase64Url: key,
      ciphertextBase64Url: encrypted.ciphertextBase64Url,
      ivBase64Url: encrypted.ivBase64Url,
    );
    final restored = SharedGroupSnapshot.fromJson(decryptedMap);
    expect(restored.groupName, '東京賞楓行');
    expect(restored.currency, 'HKD');
    expect(restored.totalSpent, Decimal.parse('300.00'));
    expect(restored.expenses.single.syncUuid, 'exp-uuid-001');

    final plan = restored.computePlan(claimedMemberId: 2);
    expect(plan.length, 1);
    expect(plan.single.fromMemberName, '小明');
    expect(plan.single.toMemberName, 'Anson');
    expect(plan.single.amount, Decimal.parse('100.00'));

    // Wrong key or tampered ciphertext must fail authentication
    final wrongKey = SharedGroupCrypto.generateEncryptionKey();
    await expectLater(
      SharedGroupCrypto.decryptJson(
        keyBase64Url: wrongKey,
        ciphertextBase64Url: encrypted.ciphertextBase64Url,
        ivBase64Url: encrypted.ivBase64Url,
      ),
      throwsA(isA<ValidationError>()),
    );
  });

  test('URL builder & parser support https and pocketledger:// deep links', () {
    final key = SharedGroupCrypto.generateEncryptionKey();
    final url = SharedGroupCrypto.buildShareUrl(
      serverBaseUrl: 'https://pocketledger-share.example.workers.dev/',
      shareId: 'AbCdEf123456',
      encryptionKey: key,
    );
    expect(
      url,
      'https://pocketledger-share.example.workers.dev/s/AbCdEf123456#k=$key',
    );

    final parsedHttps = SharedGroupCrypto.parseShareUrl(url);
    expect(
      parsedHttps.serverBaseUrl,
      'https://pocketledger-share.example.workers.dev',
    );
    expect(parsedHttps.shareId, 'AbCdEf123456');
    expect(parsedHttps.encryptionKey, key);

    final deepLink =
        'pocketledger://share?url=${Uri.encodeComponent(url)}';
    final parsedDeep = SharedGroupCrypto.parseShareUrl(deepLink);
    expect(parsedDeep.canonicalShareUrl, url);
    expect(parsedDeep.shareId, 'AbCdEf123456');

    expect(
      () => SharedGroupCrypto.parseShareUrl('https://example.com/s/AbCdEf123456'),
      throwsA(isA<ValidationError>()),
    );
  });

  test('SharedGroupSnapshot strictly rejects float money values', () {
    expect(
      () => SharedGroupSnapshot.fromJson({
        'snapshot_version': 1,
        'group_name': 'Bad',
        'currency': 'HKD',
        'members': [
          {'id': 1, 'name': 'A', 'is_host': true},
        ],
        'expenses': [
          {
            'sync_uuid': 'u1',
            'payer_member_id': 1,
            'description': 'X',
            'total_amount': 12.34, // float forbidden!
            'currency': 'HKD',
            'split_mode': 'equal',
            'rounding_mode': 'integer',
            'occurred_on': '2026-12-09',
            'splits': [
              {'member_id': 1, 'share_amount': '12.34'},
            ],
          },
        ],
        'settlements': const <Object?>[],
      }),
      throwsA(isA<ValidationError>()),
    );
  });

  test('Fixed AES-256-GCM vector matches Web Crypto layout identically',
      () async {
    final fixedKeyBytes = List<int>.generate(32, (i) => i + 1);
    final fixedIvBytes = List<int>.generate(12, (i) => 10 + i);
    final keyB64 = SharedGroupCrypto.encodeBase64UrlNoPad(fixedKeyBytes);
    final enc = await SharedGroupCrypto.encryptJson(
      keyBase64Url: keyB64,
      payload: {'hello': 'pocketledger', 'amount': '88.50'},
      deterministicIvForTest: fixedIvBytes,
    );
    expect(enc.ivBase64Url, 'CgsMDQ4PEBESExQV');
    expect(
      enc.ciphertextBase64Url,
      'Ctl-Ngj96ooBf_DQp2GcuOwuIUEf0CLLlgk9PomYIU43TeI669HjUBxzr_eEIXomCiP0oVvwFYyQ',
    );
    final dec = await SharedGroupCrypto.decryptJson(
      keyBase64Url: keyB64,
      ciphertextBase64Url:
          'Ctl-Ngj96ooBf_DQp2GcuOwuIUEf0CLLlgk9PomYIU43TeI669HjUBxzr_eEIXomCiP0oVvwFYyQ',
      ivBase64Url: enc.ivBase64Url,
    );
    expect(dec['hello'], 'pocketledger');
    expect(dec['amount'], '88.50');
  });

  test('Multi-currency SharedGroupSnapshot serializes FX fields and computes HKD settlements',
      () async {
    final snapshot = SharedGroupSnapshot(
      groupName: '東京之旅',
      currency: 'HKD',
      members: const [
        SharedMemberSnapshot(id: 1, name: '我', isHost: true),
        SharedMemberSnapshot(id: 2, name: '阿明', isHost: false),
        SharedMemberSnapshot(id: 3, name: '嘉欣', isHost: false),
      ],
      expenses: [
        SharedExpenseSnapshot(
          syncUuid: 'u-flight',
          payerMemberId: 1,
          description: '東京機票',
          totalAmount: Decimal.parse('3000.00'),
          currency: 'HKD',
          fxRate: Decimal.parse('1.000000'),
          groupAmount: Decimal.parse('3000.00'),
          originalTotalAmount: Decimal.parse('3000.00'),
          splitMode: SplitMode.equal,
          roundingMode: RoundingMode.integer,
          occurredOn: DateTime(2026, 12, 10),
          splits: [
            SharedSplitSnapshot(memberId: 1, shareAmount: Decimal.parse('1000.00')),
            SharedSplitSnapshot(memberId: 2, shareAmount: Decimal.parse('1000.00')),
            SharedSplitSnapshot(memberId: 3, shareAmount: Decimal.parse('1000.00')),
          ],
        ),
        SharedExpenseSnapshot(
          syncUuid: 'u-dinner',
          payerMemberId: 2,
          description: '銀座燒肉',
          totalAmount: Decimal.parse('624.00'),
          currency: 'JPY',
          fxRate: Decimal.parse('0.052000'),
          groupAmount: Decimal.parse('624.00'),
          originalTotalAmount: Decimal.parse('12000.00'),
          splitMode: SplitMode.exact,
          roundingMode: RoundingMode.integer,
          occurredOn: DateTime(2026, 12, 10),
          splits: [
            SharedSplitSnapshot(
              memberId: 1,
              shareAmount: Decimal.parse('260.00'),
              originalShareAmount: Decimal.parse('5000.00'),
            ),
            SharedSplitSnapshot(
              memberId: 2,
              shareAmount: Decimal.parse('208.00'),
              originalShareAmount: Decimal.parse('4000.00'),
            ),
            SharedSplitSnapshot(
              memberId: 3,
              shareAmount: Decimal.parse('156.00'),
              originalShareAmount: Decimal.parse('3000.00'),
            ),
          ],
        ),
        SharedExpenseSnapshot(
          syncUuid: 'u-esim',
          payerMemberId: 3,
          description: '日本 eSIM 卡',
          totalAmount: Decimal.parse('315.00'),
          currency: 'USD',
          fxRate: Decimal.parse('7.875000'),
          groupAmount: Decimal.parse('315.00'),
          originalTotalAmount: Decimal.parse('40.00'),
          splitMode: SplitMode.equal,
          roundingMode: RoundingMode.integer,
          occurredOn: DateTime(2026, 12, 10),
          splits: [
            SharedSplitSnapshot(memberId: 1, shareAmount: Decimal.parse('105.00')),
            SharedSplitSnapshot(memberId: 2, shareAmount: Decimal.parse('105.00')),
            SharedSplitSnapshot(memberId: 3, shareAmount: Decimal.parse('105.00')),
          ],
        ),
      ],
      settlements: const [],
    );

    final key = SharedGroupCrypto.generateEncryptionKey();
    final cipher = await SharedGroupCrypto.encryptJson(
      keyBase64Url: key,
      payload: snapshot.toJson(),
    );
    final decodedMap = await SharedGroupCrypto.decryptJson(
      keyBase64Url: key,
      ciphertextBase64Url: cipher.ciphertextBase64Url,
      ivBase64Url: cipher.ivBase64Url,
    );
    final decoded = SharedGroupSnapshot.fromJson(decodedMap);

    expect(formatMoneyString(decoded.totalSpent), '3939.00');
    final dinner = decoded.expenses[1];
    expect(dinner.isForeignCurrency('HKD'), isTrue);
    expect(formatMoneyString(dinner.effectiveOriginalTotalAmount), '12000.00');
    expect(formatMoneyString(dinner.effectiveGroupAmount), '624.00');
    expect(formatMoneyString(dinner.splits.first.originalShareAmount!), '5000.00');

    final balances = {
      for (final b in decoded.computeBalances(claimedMemberId: 1))
        b.memberId: b.netBalance,
    };
    expect(formatMoneyString(balances[1]!), '1635.00');
    expect(formatMoneyString(balances[2]!), '-689.00');
    expect(formatMoneyString(balances[3]!), '-946.00');
    final plan = decoded.computePlan(claimedMemberId: 1);
    expect(plan.length, 2);
  });
}
