import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/quick_entry.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/quick_entry.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;

  group('parseQuickEntryText valid golden vectors', () {
    final validCases = payload['valid_cases'] as List<dynamic>;
    for (final rawCase in validCases) {
      final item = rawCase as Map<String, dynamic>;
      final input = item['input'] as String;

      test('parses "$input"', () {
        final parsed = parseQuickEntryText(input);
        expect(parsed.transactionType.value, item['transaction_type']);
        expect(formatMoneyString(parsed.amount), item['amount']);
        expect(parsed.note, item['note']);
        expect(parsed.categoryName, item['category_name']);
        expect(parsed.accountName, item['account_name']);
      });
    }
  });

  group('parseQuickEntryText invalid golden vectors', () {
    final invalidCases = payload['invalid_cases'] as List<dynamic>;
    for (final rawCase in invalidCases) {
      final item = rawCase as Map<String, dynamic>;
      final input = item['input'] as String;
      final expectedError = item['error'] as String;

      test('rejects "$input"', () {
        expect(
          () => parseQuickEntryText(input),
          throwsA(
            isA<ValidationError>().having(
              (e) => e.message,
              'message',
              expectedError,
            ),
          ),
        );
      });
    }
  });
}
