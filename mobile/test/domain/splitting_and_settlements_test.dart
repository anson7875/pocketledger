import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/settlements.dart';
import 'package:pocketledger_mobile/domain/splitting.dart';

Map<String, dynamic> _loadVectors(String name) {
  final direct = File('../shared/test_vectors/$name');
  final fallback = File('shared/test_vectors/$name');
  final file = direct.existsSync() ? direct : fallback;
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  test('splitting domain matches Python golden vectors', () {
    final vectors = _loadVectors('splitting.json');
    for (final raw in vectors['valid_cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final participants = [
        for (final p in tc['participants'] as List<dynamic>)
          SplitInput(
            memberId: (p as Map<String, dynamic>)['id'] as int,
            exactAmount: p['exact'] != null
                ? Decimal.parse(p['exact'] as String)
                : null,
            shares: p['shares'] != null
                ? Decimal.parse(p['shares'] as String)
                : null,
          ),
      ];
      final res = calculateExpenseSplits(
        totalAmount: Decimal.parse(tc['total'] as String),
        payerMemberId: tc['payer_id'] as int,
        splitMode: SplitMode.fromValue(tc['split_mode'] as String),
        roundingMode: RoundingMode.fromValue(tc['rounding_mode'] as String),
        participants: participants,
      );
      final expected = tc['expected'] as Map<String, dynamic>;
      expect(
        res.length,
        expected.length,
        reason: 'Split count mismatch for ${tc['name']}',
      );
      for (final entry in expected.entries) {
        final key = int.parse(entry.key);
        expect(
          formatMoneyString(res[key]!),
          entry.value,
          reason: 'Split amount mismatch for ${tc['name']} member=$key',
        );
      }
    }

    for (final raw in vectors['invalid_cases'] as List<dynamic>) {
      final tc = raw as Map<String, dynamic>;
      final participants = [
        for (final p in tc['participants'] as List<dynamic>)
          SplitInput(
            memberId: (p as Map<String, dynamic>)['id'] as int,
            exactAmount: p['exact'] != null
                ? Decimal.parse(p['exact'] as String)
                : null,
            shares: p['shares'] != null
                ? Decimal.parse(p['shares'] as String)
                : null,
          ),
      ];
      expect(
        () => calculateExpenseSplits(
          totalAmount: Decimal.parse(tc['total'] as String),
          payerMemberId: tc['payer_id'] as int,
          splitMode: SplitMode.fromValue(tc['split_mode'] as String),
          roundingMode: RoundingMode.fromValue(tc['rounding_mode'] as String),
          participants: participants,
        ),
        throwsA(isA<ValidationError>()),
        reason: 'Expected ValidationError for ${tc['name']}',
      );
    }
  });

  test('settlements domain matches Python golden vectors', () {
    final vectors = _loadVectors('settlements.json');
    final members = [
      for (final raw in vectors['members'] as List<dynamic>)
        (
          (raw as Map<String, dynamic>)['id'] as int,
          raw['name'] as String,
          raw['is_self'] as bool,
        ),
    ];
    final expenses = [
      for (final raw in vectors['expenses'] as List<dynamic>)
        SettlementExpenseInput(
          payerMemberId: (raw as Map<String, dynamic>)['payer_id'] as int,
          totalAmount: Decimal.parse(raw['total'] as String),
          splits: [
            for (final sp in raw['splits'] as List<dynamic>)
              (
                (sp as Map<String, dynamic>)['member_id'] as int,
                Decimal.parse(sp['share'] as String),
              ),
          ],
        ),
    ];
    final settlements = [
      for (final raw in vectors['settlements'] as List<dynamic>)
        (
          (raw as Map<String, dynamic>)['from_id'] as int,
          raw['to_id'] as int,
          Decimal.parse(raw['amount'] as String),
        ),
    ];

    final balances = calculateNetBalances(
      members: members,
      expenses: expenses,
      settlements: settlements,
    );
    final expBalances = vectors['expected_balances'] as List<dynamic>;
    expect(balances.length, expBalances.length);
    for (var i = 0; i < balances.length; i++) {
      final exp = expBalances[i] as Map<String, dynamic>;
      expect(balances[i].memberId, exp['member_id']);
      expect(balances[i].memberName, exp['member_name']);
      expect(balances[i].isSelf, exp['is_self']);
      expect(formatMoneyString(balances[i].netBalance), exp['net_balance']);
    }

    final plan = computeSettlementPlan(balances);
    final expPlan = vectors['expected_plan'] as List<dynamic>;
    expect(plan.length, expPlan.length);
    for (var i = 0; i < plan.length; i++) {
      final exp = expPlan[i] as Map<String, dynamic>;
      expect(plan[i].fromMemberId, exp['from_member_id']);
      expect(plan[i].fromMemberName, exp['from_member_name']);
      expect(plan[i].toMemberId, exp['to_member_id']);
      expect(plan[i].toMemberName, exp['to_member_name']);
      expect(formatMoneyString(plan[i].amount), exp['amount']);
    }

    final summary = formatSettlementSummary(
      groupName: '西貢週末聚餐',
      currency: 'HKD',
      totalSpent: Decimal.parse('1520.00'),
      plan: plan,
    );
    expect(summary, vectors['expected_summary']);

    final settledSummary = formatSettlementSummary(
      groupName: '已結清測試',
      currency: 'HKD',
      totalSpent: Decimal.parse('100.00'),
      plan: const [],
    );
    expect(settledSummary, vectors['expected_settled_summary']);
  });
}
