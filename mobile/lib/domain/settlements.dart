import 'package:decimal/decimal.dart';

import 'money.dart';

class MemberBalance {
  const MemberBalance({
    required this.memberId,
    required this.memberName,
    required this.isSelf,
    required this.netBalance,
  });

  final int memberId;
  final String memberName;
  final bool isSelf;
  final Decimal netBalance;
}

class SuggestedTransfer {
  const SuggestedTransfer({
    required this.fromMemberId,
    required this.fromMemberName,
    required this.toMemberId,
    required this.toMemberName,
    required this.amount,
  });

  final int fromMemberId;
  final String fromMemberName;
  final int toMemberId;
  final String toMemberName;
  final Decimal amount;
}

class SettlementExpenseInput {
  const SettlementExpenseInput({
    required this.payerMemberId,
    required this.totalAmount,
    required this.splits,
  });

  final int payerMemberId;
  final Decimal totalAmount;
  final List<(int memberId, Decimal shareAmount)> splits;
}

/// Compute signed Net Balance per member from Group Expenses and Settlement Records.
List<MemberBalance> calculateNetBalances({
  required List<(int memberId, String memberName, bool isSelf)> members,
  required List<SettlementExpenseInput> expenses,
  required List<(int fromMemberId, int toMemberId, Decimal amount)> settlements,
}) {
  final balances = <int, Decimal>{
    for (final (memberId, _, _) in members) memberId: zeroMoney,
  };

  for (final exp in expenses) {
    if (balances.containsKey(exp.payerMemberId)) {
      balances[exp.payerMemberId] =
          balances[exp.payerMemberId]! + quantizeMoney(exp.totalAmount);
    }
    for (final (participantId, shareAmount) in exp.splits) {
      if (balances.containsKey(participantId)) {
        balances[participantId] =
            balances[participantId]! - quantizeMoney(shareAmount);
      }
    }
  }

  for (final (fromId, toId, amount) in settlements) {
    final qAmount = quantizeMoney(amount);
    if (balances.containsKey(fromId)) {
      balances[fromId] = balances[fromId]! + qAmount;
    }
    if (balances.containsKey(toId)) {
      balances[toId] = balances[toId]! - qAmount;
    }
  }

  return [
    for (final (memberId, memberName, isSelf) in members)
      MemberBalance(
        memberId: memberId,
        memberName: memberName,
        isSelf: isSelf,
        netBalance: quantizeMoney(balances[memberId]!),
      ),
  ];
}

/// Generate minimal member-to-member transfers to settle all Net Balances to zero.
List<SuggestedTransfer> computeSettlementPlan(List<MemberBalance> balances) {
  final names = <int, String>{
    for (final item in balances) item.memberId: item.memberName,
  };
  final creditors = <int, Decimal>{};
  final debtors = <int, Decimal>{};

  for (final item in balances) {
    final amt = quantizeMoney(item.netBalance);
    if (amt > zeroMoney) {
      creditors[item.memberId] = amt;
    } else if (amt < zeroMoney) {
      debtors[item.memberId] = amt.abs();
    }
  }

  final plan = <SuggestedTransfer>[];

  while (creditors.isNotEmpty && debtors.isNotEmpty) {
    (int debtorId, int creditorId, Decimal amount)? exactPair;
    final sortedDebtors = debtors.keys.toList()..sort();
    final sortedCreditors = creditors.keys.toList()..sort();

    for (final debtorId in sortedDebtors) {
      final debtAmt = debtors[debtorId]!;
      for (final creditorId in sortedCreditors) {
        if (creditors[creditorId] == debtAmt) {
          exactPair = (debtorId, creditorId, debtAmt);
          break;
        }
      }
      if (exactPair != null) {
        break;
      }
    }

    if (exactPair != null) {
      final (dId, cId, amount) = exactPair;
      plan.add(
        SuggestedTransfer(
          fromMemberId: dId,
          fromMemberName: names[dId] ?? '',
          toMemberId: cId,
          toMemberName: names[cId] ?? '',
          amount: amount,
        ),
      );
      debtors.remove(dId);
      creditors.remove(cId);
      continue;
    }

    // Greedily match largest creditor with largest debtor (tie-break smaller ID).
    final cId = sortedCreditors.reduce((best, id) {
      final cmp = creditors[id]!.compareTo(creditors[best]!);
      if (cmp > 0) return id;
      if (cmp < 0) return best;
      return id < best ? id : best;
    });
    final dId = sortedDebtors.reduce((best, id) {
      final cmp = debtors[id]!.compareTo(debtors[best]!);
      if (cmp > 0) return id;
      if (cmp < 0) return best;
      return id < best ? id : best;
    });

    final cAmt = creditors[cId]!;
    final dAmt = debtors[dId]!;
    final transferAmount = cAmt <= dAmt ? cAmt : dAmt;
    plan.add(
      SuggestedTransfer(
        fromMemberId: dId,
        fromMemberName: names[dId] ?? '',
        toMemberId: cId,
        toMemberName: names[cId] ?? '',
        amount: quantizeMoney(transferAmount),
      ),
    );

    final remCred = quantizeMoney(cAmt - transferAmount);
    final remDebt = quantizeMoney(dAmt - transferAmount);
    if (remCred > zeroMoney) {
      creditors[cId] = remCred;
    } else {
      creditors.remove(cId);
    }
    if (remDebt > zeroMoney) {
      debtors[dId] = remDebt;
    } else {
      debtors.remove(dId);
    }
  }

  return plan;
}

/// Format a clean Traditional Chinese Settlement Plan summary for messaging apps.
String formatSettlementSummary({
  required String groupName,
  required String currency,
  required Decimal totalSpent,
  required List<SuggestedTransfer> plan,
}) {
  final lines = <String>[
    '【$groupName】分帳結算',
    '群組總支出：${formatMoney(totalSpent, currency: currency)}',
  ];
  if (plan.isEmpty) {
    lines.add('所有成員帳目已結清！');
    return lines.join('\n');
  }
  lines.add('最少轉帳建議：');
  for (final item in plan) {
    lines.add(
      '• ${item.fromMemberName} → ${item.toMemberName}：${formatMoney(item.amount, currency: currency)}',
    );
  }
  return lines.join('\n');
}
