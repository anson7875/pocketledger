import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/balances.dart';
import 'package:pocketledger_mobile/domain/money.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/balances.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;
  final cases = payload['cases'] as List<dynamic>;

  group('calculateAccountBalance golden vectors', () {
    for (final rawCase in cases) {
      final item = rawCase as Map<String, dynamic>;
      final initial = item['initial_balance'] as String;
      final inflows = item['inflows'] as String;
      final outflows = item['outflows'] as String;
      final expected = item['expected'] as String;

      test('($initial + $inflows - $outflows) == $expected', () {
        final actual = calculateAccountBalance(
          Decimal.parse(initial),
          inflows: Decimal.parse(inflows),
          outflows: Decimal.parse(outflows),
        );
        expect(formatMoneyString(actual), expected);
      });
    }
  });
}
