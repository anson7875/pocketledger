import 'dart:math' as math;

const double _maxColOverlapRatio = 0.35;

/// Single detected text region with spatial pixel layout coordinates (non-monetary).
class OcrBox {
  const OcrBox({
    required this.text,
    required this.xLeft,
    required this.yCenter,
    required this.height,
    this.score = 1.0,
    this.xRight,
  });

  final String text;
  final double xLeft;
  final double yCenter;
  final double height;
  final double score;
  final double? xRight;
}

double _horizontalOverlapRatio(OcrBox a, OcrBox b) {
  if (a.xRight == null || b.xRight == null) {
    return 0.0;
  }
  final overlap =
      math.min(a.xRight!, b.xRight!) - math.max(a.xLeft, b.xLeft);
  if (overlap <= 0.0) {
    return 0.0;
  }
  final minWidth = math.max(
    1.0,
    math.min(a.xRight! - a.xLeft, b.xRight! - b.xLeft),
  );
  return overlap / minWidth;
}

/// Merge vertically aligned OCR text boxes without colliding overlapping columns.
/// Mirrors `pocketledger.ocr.rapid_engine.group_ocr_boxes_into_lines` 1:1.
List<String> groupOcrBoxesIntoLines(
  List<OcrBox> boxes, {
  double minScore = 0.35,
}) {
  final filtered = [
    for (final b in boxes)
      if (b.text.trim().isNotEmpty && b.score >= minScore) b,
  ];
  if (filtered.isEmpty) {
    return const [];
  }

  final ordered = List<OcrBox>.of(filtered)
    ..sort((a, b) {
      final byY = a.yCenter.compareTo(b.yCenter);
      if (byY != 0) {
        return byY;
      }
      return a.xLeft.compareTo(b.xLeft);
    });

  final rows = <List<OcrBox>>[];
  final rowCenters = <double>[];
  final rowHeights = <double>[];

  for (final box in ordered) {
    int? matchedIdx;
    var bestDist = double.infinity;

    for (var idx = 0; idx < rowCenters.length; idx++) {
      final rowY = rowCenters[idx];
      final rowH = rowHeights[idx];
      final tolerance = math.max(math.max(box.height, rowH), 8.0) * 0.6;
      final dist = (box.yCenter - rowY).abs();
      if (dist > tolerance) {
        continue;
      }
      final overlapsExisting = rows[idx].any(
        (existing) =>
            _horizontalOverlapRatio(box, existing) > _maxColOverlapRatio,
      );
      if (overlapsExisting) {
        continue;
      }
      if (dist < bestDist) {
        bestDist = dist;
        matchedIdx = idx;
      }
    }

    if (matchedIdx == null) {
      rows.add([box]);
      rowCenters.add(box.yCenter);
      rowHeights.add(box.height);
    } else {
      final row = rows[matchedIdx];
      row.add(box);
      var ySum = 0.0;
      var maxH = 0.0;
      for (final item in row) {
        ySum += item.yCenter;
        if (item.height > maxH) {
          maxH = item.height;
        }
      }
      rowCenters[matchedIdx] = ySum / row.length;
      rowHeights[matchedIdx] = maxH;
    }
  }

  final paired = [
    for (var i = 0; i < rows.length; i++)
      (y: rowCenters[i], height: rowHeights[i], row: rows[i]),
  ]..sort((a, b) => a.y.compareTo(b.y));

  var medGap = 0.0;
  var medHeight = 0.0;
  if (paired.length >= 4) {
    final posGaps = <double>[
      for (var i = 0; i < paired.length - 1; i++)
        if (paired[i + 1].y > paired[i].y) paired[i + 1].y - paired[i].y,
    ]..sort();
    if (posGaps.isNotEmpty) {
      medGap = posGaps[posGaps.length ~/ 2];
    }
    final heightsSorted = [for (final p in paired) p.height]..sort();
    medHeight = heightsSorted[heightsSorted.length ~/ 2];
  }

  final lines = <String>[];
  for (var idx = 0; idx < paired.length; idx++) {
    final entry = paired[idx];
    if (idx > 0 && medGap > 0.0) {
      final gap = entry.y - paired[idx - 1].y;
      if (gap >= math.max(medGap * 1.65, medHeight * 1.4)) {
        lines.add('---');
      }
    }
    final row = List<OcrBox>.of(entry.row)
      ..sort((a, b) => a.xLeft.compareTo(b.xLeft));
    final joined = [
      for (final item in row)
        if (item.text.trim().isNotEmpty) item.text.trim(),
    ].join('  ');
    if (joined.isNotEmpty) {
      lines.add(joined);
    }
  }
  return lines;
}
