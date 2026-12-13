import 'package:decimal/decimal.dart';

import 'money.dart';

/// Pure-domain calculator state for PocketLedger's integrated numeric keypad.
///
/// Supports exact base-10 [Decimal] addition and subtraction without `double`.
class AmountCalculatorState {
  const AmountCalculatorState([this.expression = '0']);

  factory AmountCalculatorState.fromDecimal(Decimal amount) {
    final quantized = quantizeMoney(amount);
    return AmountCalculatorState(_formatCleanDecimal(quantized));
  }

  static const int _maxIntegerDigits = 10;
  static const int _maxFractionDigits = 2;

  final String expression;

  /// True when the expression contains a binary `+` or `-` operator.
  bool get hasOperator =>
      expression.length > 1 &&
      RegExp(r'[+-]').hasMatch(expression.substring(1));

  /// Expression formatted with thin breathing spaces around operators, e.g. `68 + 15`.
  String get formattedExpression {
    if (expression.isEmpty) {
      return '0';
    }
    final buffer = StringBuffer();
    for (var i = 0; i < expression.length; i++) {
      final ch = expression[i];
      if ((ch == '+' || ch == '-') && i > 0) {
        buffer.write(' $ch ');
      } else {
        buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  /// Evaluates the pending expression on the fly when an operator is present,
  /// ignoring a dangling trailing `+` / `-` so live preview remains smooth.
  Decimal? get previewValue {
    if (!hasOperator) {
      return null;
    }
    return tryEvaluate(ignoreTrailingOperator: true);
  }

  /// Evaluates [expression] left-to-right using exact [Decimal] arithmetic.
  Decimal? tryEvaluate({bool ignoreTrailingOperator = false}) {
    var expr = expression.trim();
    if (expr.isEmpty) {
      return null;
    }
    if (ignoreTrailingOperator && _endsWithOperator(expr)) {
      expr = expr.substring(0, expr.length - 1);
    }
    if (expr.isEmpty || _endsWithOperator(expr)) {
      return null;
    }

    final ops = <String>[];
    final operands = <Decimal>[];
    var start = 0;

    for (var i = 1; i < expr.length; i++) {
      final ch = expr[i];
      if (ch == '+' || ch == '-') {
        final token = expr.substring(start, i);
        final parsed = _tryParseOperand(token);
        if (parsed == null) {
          return null;
        }
        operands.add(parsed);
        ops.add(ch);
        start = i + 1;
      }
    }

    final tailToken = expr.substring(start);
    final tailParsed = _tryParseOperand(tailToken);
    if (tailParsed == null) {
      return null;
    }
    operands.add(tailParsed);

    var total = operands.first;
    for (var i = 0; i < ops.length; i++) {
      final next = operands[i + 1];
      total = ops[i] == '+' ? (total + next) : (total - next);
    }
    return quantizeMoney(total);
  }

  /// Appends a single ASCII digit `0`–`9` following currency precision rules.
  AmountCalculatorState inputDigit(String digit) {
    if (digit.length != 1 || digit.codeUnitAt(0) < 48 || digit.codeUnitAt(0) > 57) {
      return this;
    }

    final segment = _currentSegment;
    if (segment == '0') {
      if (digit == '0') {
        return this;
      }
      final replaced =
          '${expression.substring(0, expression.length - 1)}$digit';
      return AmountCalculatorState(replaced);
    }

    final dotIndex = segment.indexOf('.');
    if (dotIndex != -1) {
      final fracCount = segment.length - dotIndex - 1;
      if (fracCount >= _maxFractionDigits) {
        return this;
      }
    } else {
      final intDigits = segment.startsWith('-') ? segment.length - 1 : segment.length;
      if (intDigits >= _maxIntegerDigits) {
        return this;
      }
    }

    return AmountCalculatorState('$expression$digit');
  }

  /// Appends a decimal point to the active operand if not already present.
  AmountCalculatorState inputDecimal() {
    if (_endsWithOperator(expression)) {
      return AmountCalculatorState('${expression}0.');
    }
    if (_currentSegment.contains('.')) {
      return this;
    }
    return AmountCalculatorState('$expression.');
  }

  /// Appends or swaps a binary `+` or `-` operator.
  AmountCalculatorState inputOperator(String op) {
    if (op != '+' && op != '-') {
      return this;
    }
    if (expression == '0') {
      return this;
    }
    var base = expression;
    if (_endsWithOperator(base)) {
      base = base.substring(0, base.length - 1);
      return AmountCalculatorState('$base$op');
    }
    if (base.endsWith('.')) {
      base = base.substring(0, base.length - 1);
      if (base.isEmpty || base == '0') {
        return const AmountCalculatorState('0');
      }
    }
    return AmountCalculatorState('$base$op');
  }

  /// Removes the last character, falling back to `'0'` when empty.
  AmountCalculatorState backspace() {
    if (expression.length <= 1) {
      return const AmountCalculatorState('0');
    }
    final next = expression.substring(0, expression.length - 1);
    if (next.isEmpty || next == '-') {
      return const AmountCalculatorState('0');
    }
    return AmountCalculatorState(next);
  }

  /// Resets the keypad expression to `'0'`.
  AmountCalculatorState clear() => const AmountCalculatorState('0');

  /// Evaluates the expression in place, returning an error if not positive.
  ({AmountCalculatorState state, String? error}) evaluateToResult() {
    final evaluated = tryEvaluate(ignoreTrailingOperator: true);
    if (evaluated == null) {
      return (state: this, error: '請輸入有效金額。');
    }
    if (evaluated <= Decimal.zero) {
      return (state: this, error: '金額必須大於 0。');
    }
    return (
      state: AmountCalculatorState(_formatCleanDecimal(evaluated)),
      error: null,
    );
  }

  String get _currentSegment {
    final lastOp = _lastOperatorIndex(expression);
    return lastOp == -1 ? expression : expression.substring(lastOp + 1);
  }

  static bool _endsWithOperator(String expr) {
    if (expr.isEmpty) {
      return false;
    }
    final last = expr[expr.length - 1];
    return last == '+' || last == '-';
  }

  static int _lastOperatorIndex(String expr) {
    for (var i = expr.length - 1; i >= 1; i--) {
      final ch = expr[i];
      if (ch == '+' || ch == '-') {
        return i;
      }
    }
    return -1;
  }

  static Decimal? _tryParseOperand(String raw) {
    if (raw.isEmpty || raw == '.') {
      return null;
    }
    final normalized = raw.endsWith('.') ? raw.substring(0, raw.length - 1) : raw;
    if (normalized.isEmpty || normalized == '-') {
      return null;
    }
    return Decimal.tryParse(normalized);
  }

  static String _formatCleanDecimal(Decimal value) {
    final fixed = quantizeMoney(value).toStringAsFixed(2);
    if (fixed.endsWith('.00')) {
      return fixed.substring(0, fixed.length - 3);
    }
    if (fixed.contains('.') && fixed.endsWith('0')) {
      return fixed.substring(0, fixed.length - 1);
    }
    return fixed;
  }
}
