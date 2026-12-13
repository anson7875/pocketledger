import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/ocr_grouping.dart';

void main() {
  final vectorFile = File('../shared/test_vectors/ocr_grouping.json');
  final payload =
      jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;
  final cases = payload['cases'] as List<dynamic>;

  group('groupOcrBoxesIntoLines golden vectors', () {
    for (final rawCase in cases) {
      final scenario = rawCase as Map<String, dynamic>;
      final name = scenario['name'] as String;
      final rawBoxes = scenario['boxes'] as List<dynamic>;
      final boxes = [
        for (final raw in rawBoxes)
          OcrBox(
            text: (raw as Map<String, dynamic>)['text'] as String,
            xLeft: (raw['x_left'] as num).toDouble(),
            yCenter: (raw['y_center'] as num).toDouble(),
            height: (raw['height'] as num).toDouble(),
            score: (raw['score'] as num).toDouble(),
            xRight: (raw['x_right'] as num?)?.toDouble(),
          ),
      ];
      final expected = (scenario['expected'] as List<dynamic>).cast<String>();

      test('scenario: $name', () {
        expect(groupOcrBoxesIntoLines(boxes), expected);
      });
    }
  });
}
