import 'package:decimal/decimal.dart';

import 'enums.dart';
import 'errors.dart';
import 'money.dart';

final Decimal _hundred = Decimal.fromInt(100);
final Decimal _cent = Decimal.parse('0.01');

class SplitInput {
  const SplitInput({
    required this.memberId,
    this.exactAmount,
    this.shares,
  });

  final int memberId;
  final Decimal? exactAmount;
  final Decimal? shares;
}

Map<int, Decimal> _distributeExactCents(
  Decimal totalAmount,
  Map<int, Decimal> weights,
  int payerMemberId,
) {
  final totalCents = (totalAmount * _hundred).toBigInt().toInt();
  var totalWeight = zeroMoney;
  for (final w in weights.values) {
    totalWeight += w;
  }

  final floors = <int, int>{};
  final remainders = <({Decimal rem, bool notPayer, int memberId})>[];

  for (final entry in weights.entries) {
    final exactCents =
        (Decimal.fromInt(totalCents) * entry.value) / totalWeight;
    final floorCents = exactCents.numerator ~/ exactCents.denominator;
    floors[entry.key] = floorCents.toInt();
    final remRatio = exactCents - Decimal.fromBigInt(floorCents).toRational();
    final rem = remRatio.toDecimal(scaleOnInfinitePrecision: 18);
    remainders.add((
      rem: rem,
      notPayer: entry.key != payerMemberId,
      memberId: entry.key,
    ));
  }

  final allocated = floors.values.fold<int>(0, (acc, v) => acc + v);
  final leftover = totalCents - allocated;

  remainders.sort((a, b) {
    final byRemDesc = b.rem.compareTo(a.rem);
    if (byRemDesc != 0) {
      return byRemDesc;
    }
    if (a.notPayer != b.notPayer) {
      return a.notPayer ? 1 : -1;
    }
    return a.memberId.compareTo(b.memberId);
  });

  for (var idx = 0; idx < leftover; idx++) {
    final memberId = remainders[idx].memberId;
    floors[memberId] = (floors[memberId] ?? 0) + 1;
  }

  return {
    for (final entry in floors.entries)
      entry.key: quantizeMoney(Decimal.fromInt(entry.value) * _cent),
  };
}

Map<int, Decimal> _distributeIntegerLargestRemainder(
  Decimal totalAmount,
  Map<int, Decimal> weights,
  int payerMemberId,
  List<int> orderedMemberIds,
) {
  final wholeDollars = totalAmount.floor().toBigInt().toInt();
  final fractionalCents =
      quantizeMoney(totalAmount - Decimal.fromInt(wholeDollars));

  var totalWeight = zeroMoney;
  for (final w in weights.values) {
    totalWeight += w;
  }

  final floors = <int, int>{};
  final remainders = <({Decimal rem, bool notPayer, int memberId})>[];

  for (final entry in weights.entries) {
    final exactDollars =
        (Decimal.fromInt(wholeDollars) * entry.value) / totalWeight;
    final floorDollars = exactDollars.numerator ~/ exactDollars.denominator;
    floors[entry.key] = floorDollars.toInt();
    final remRatio =
        exactDollars - Decimal.fromBigInt(floorDollars).toRational();
    final rem = remRatio.toDecimal(scaleOnInfinitePrecision: 18);
    remainders.add((
      rem: rem,
      notPayer: entry.key != payerMemberId,
      memberId: entry.key,
    ));
  }

  final allocated = floors.values.fold<int>(0, (acc, v) => acc + v);
  final leftover = wholeDollars - allocated;

  remainders.sort((a, b) {
    final byRemDesc = b.rem.compareTo(a.rem);
    if (byRemDesc != 0) {
      return byRemDesc;
    }
    if (a.notPayer != b.notPayer) {
      return a.notPayer ? 1 : -1;
    }
    return a.memberId.compareTo(b.memberId);
  });

  for (var idx = 0; idx < leftover; idx++) {
    final memberId = remainders[idx].memberId;
    floors[memberId] = (floors[memberId] ?? 0) + 1;
  }

  final result = {
    for (final entry in floors.entries)
      entry.key: quantizeMoney(Decimal.fromInt(entry.value)),
  };
  if (fractionalCents > zeroMoney) {
    final targetId = result.containsKey(payerMemberId)
        ? payerMemberId
        : orderedMemberIds.first;
    result[targetId] = quantizeMoney(result[targetId]! + fractionalCents);
  }
  return result;
}

/// Compute per-member Expense Split amounts preserving sum == [totalAmount].
Map<int, Decimal> calculateExpenseSplits({
  required Decimal totalAmount,
  required int payerMemberId,
  required SplitMode splitMode,
  required RoundingMode roundingMode,
  required List<SplitInput> participants,
}) {
  final qTotal = quantizeMoney(totalAmount);
  if (qTotal <= zeroMoney) {
    throw const ValidationError('分帳總金額必須大於 0。');
  }
  if (participants.isEmpty) {
    throw const ValidationError('請至少選擇一位分帳成員。');
  }

  final seenIds = <int>{};
  final orderedIds = <int>[];
  for (final p in participants) {
    if (!seenIds.add(p.memberId)) {
      throw const ValidationError('分帳成員不可重複。');
    }
    orderedIds.add(p.memberId);
  }

  if (splitMode == SplitMode.exact) {
    final exactSplits = <int, Decimal>{};
    var runningSum = zeroMoney;
    for (final p in participants) {
      final rawExact = p.exactAmount;
      if (rawExact == null) {
        throw const ValidationError('指定金額模式必須為每位成員填寫金額。');
      }
      final amt = quantizeMoney(rawExact);
      if (amt < zeroMoney) {
        throw const ValidationError('成員分攤金額不可小於 0。');
      }
      exactSplits[p.memberId] = amt;
      runningSum += amt;
    }
    if (quantizeMoney(runningSum) != qTotal) {
      throw const ValidationError('指定金額加總必須等於分帳總金額。');
    }
    return exactSplits;
  }

  final weights = <int, Decimal>{};
  for (final p in participants) {
    if (splitMode == SplitMode.equal) {
      weights[p.memberId] = Decimal.one;
    } else {
      final shares = p.shares;
      if (shares == null) {
        throw const ValidationError('份數模式必須為每位成員填寫份數。');
      }
      if (shares <= zeroMoney) {
        throw const ValidationError('成員份數必須大於 0。');
      }
      weights[p.memberId] = shares;
    }
  }

  if (roundingMode == RoundingMode.exactCent) {
    return _distributeExactCents(qTotal, weights, payerMemberId);
  }

  var totalWeight = zeroMoney;
  for (final w in weights.values) {
    totalWeight += w;
  }

  if (weights.containsKey(payerMemberId)) {
    var nonPayerSum = zeroMoney;
    final splits = <int, Decimal>{};
    for (final memberId in orderedIds) {
      if (memberId == payerMemberId) {
        continue;
      }
      final rawShare = (qTotal * weights[memberId]!) / totalWeight;
      final num = rawShare.numerator;
      final den = rawShare.denominator;
      final ceilDollars = num == BigInt.zero
          ? BigInt.zero
          : (num + den - BigInt.one) ~/ den;
      final roundedUp = quantizeMoney(Decimal.fromBigInt(ceilDollars));
      splits[memberId] = roundedUp;
      nonPayerSum += roundedUp;
    }
    final payerShare = quantizeMoney(qTotal - nonPayerSum);
    if (payerShare >= zeroMoney) {
      splits[payerMemberId] = payerShare;
      return {for (final id in orderedIds) id: splits[id]!};
    }
  }

  return _distributeIntegerLargestRemainder(
    qTotal,
    weights,
    payerMemberId,
    orderedIds,
  );
}
