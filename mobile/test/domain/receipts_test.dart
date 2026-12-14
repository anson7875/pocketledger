import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/receipts.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/receipts.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;

  group('maskReceiptPii golden vectors', () {
    final piiCases = payload['pii_cases'] as List<dynamic>;
    for (var i = 0; i < piiCases.length; i++) {
      final item = piiCases[i] as Map<String, dynamic>;
      test('pii case #$i', () {
        expect(
          maskReceiptPii(item['input'] as String),
          item['expected'] as String,
        );
      });
    }
  });

  group('parseReceiptText golden vectors', () {
    final receiptCases = payload['receipt_cases'] as List<dynamic>;
    for (final rawCase in receiptCases) {
      final item = rawCase as Map<String, dynamic>;
      final name = item['name'] as String;

      test('receipt scenario: $name', () {
        final rawInput = item['raw'];
        final Object input = rawInput is List<dynamic>
            ? rawInput.cast<String>()
            : rawInput as String;
        final parsed = parseReceiptText(input, currency: 'HKD');

        expect(parsed.merchant, item['merchant']);
        final expectedDate = item['occurred_on'] as String?;
        expect(
          parsed.occurredOn != null ? _fmtIso(parsed.occurredOn!) : null,
          expectedDate,
        );
        expect(
          parsed.totalAmount != null
              ? formatMoneyString(parsed.totalAmount!)
              : null,
          item['total_amount'],
        );
        expect(parsed.currency, item['currency']);
        expect(parsed.referenceNo, item['reference_no']);
        expect(parsed.maskedText, item['masked_text']);
        expect(parsed.fingerprint, item['fingerprint']);
        expect(parsed.suggestedNote, item['suggested_note']);
        expect(parsed.totalIsEstimated, item['total_is_estimated']);

        final expectedItems = item['items'] as List<dynamic>;
        expect(parsed.items.length, expectedItems.length);
        for (var idx = 0; idx < parsed.items.length; idx++) {
          final actualLine = parsed.items[idx];
          final expectedLine = expectedItems[idx] as Map<String, dynamic>;
          expect(actualLine.description, expectedLine['description']);
          expect(formatMoneyString(actualLine.amount), expectedLine['amount']);
          expect(actualLine.quantity, expectedLine['quantity']);
        }
      });
    }
  });
}

String _fmtIso(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}
