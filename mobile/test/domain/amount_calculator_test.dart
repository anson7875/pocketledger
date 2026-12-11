import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/amount_calculator.dart';

void main() {
  group('AmountCalculatorState', () {
    test('inputs digits cleanly and replaces leading zero', () {
      var calc = const AmountCalculatorState();
      expect(calc.expression, '0');

      calc = calc.inputDigit('0');
      expect(calc.expression, '0');

      calc = calc.inputDigit('6').inputDigit('8');
      expect(calc.expression, '68');
      expect(calc.formattedExpression, '68');
      expect(calc.hasOperator, isFalse);
      expect(calc.tryEvaluate(), Decimal.parse('68'));
    });

    test('enforces at most 2 decimal places per operand', () {
      var calc = const AmountCalculatorState()
          .inputDigit('1')
          .inputDigit('2')
          .inputDecimal()
          .inputDecimal()
          .inputDigit('3')
          .inputDigit('4')
          .inputDigit('5');

      expect(calc.expression, '12.34');
      expect(calc.tryEvaluate(), Decimal.parse('12.34'));
    });

    test('computes 0.1 + 0.2 using exact Decimal without float drift', () {
      var calc = const AmountCalculatorState()
          .inputDecimal()
          .inputDigit('1')
          .inputOperator('+')
          .inputDecimal()
          .inputDigit('2');

      expect(calc.expression, '0.1+0.2');
      expect(calc.formattedExpression, '0.1 + 0.2');
      expect(calc.hasOperator, isTrue);
      expect(calc.previewValue, Decimal.parse('0.3'));

      final res = calc.evaluateToResult();
      expect(res.error, isNull);
      expect(res.state.expression, '0.3');
    });

    test('chains addition and subtraction and replaces consecutive operators', () {
      var calc = const AmountCalculatorState()
          .inputDigit('6')
          .inputDigit('8')
          .inputOperator('+')
          .inputOperator('-')
          .inputDigit('1')
          .inputDigit('8')
          .inputOperator('+')
          .inputDigit('5')
          .inputDigit('0');

      expect(calc.expression, '68-18+50');
      expect(calc.formattedExpression, '68 - 18 + 50');
      expect(calc.tryEvaluate(), Decimal.parse('100'));

      final res = calc.evaluateToResult();
      expect(res.error, isNull);
      expect(res.state.expression, '100');
    });

    test('rejects non-positive totals when evaluating', () {
      final calc = const AmountCalculatorState()
          .inputDigit('1')
          .inputDigit('0')
          .inputOperator('-')
          .inputDigit('2')
          .inputDigit('0');

      final res = calc.evaluateToResult();
      expect(res.error, '金額必須大於 0。');
      expect(res.state.expression, '10-20');
    });

    test('handles dangling operator and backspace / clear transitions', () {
      var calc = const AmountCalculatorState()
          .inputDigit('5')
          .inputDigit('0')
          .inputOperator('+');

      expect(calc.hasOperator, isTrue);
      expect(calc.previewValue, Decimal.parse('50'));

      calc = calc.backspace();
      expect(calc.expression, '50');
      expect(calc.hasOperator, isFalse);

      calc = calc.backspace().backspace();
      expect(calc.expression, '0');

      calc = calc.inputDigit('9').clear();
      expect(calc.expression, '0');
    });

    test('constructs cleanly from Decimal', () {
      expect(
        AmountCalculatorState.fromDecimal(Decimal.parse('120.00')).expression,
        '120',
      );
      expect(
        AmountCalculatorState.fromDecimal(Decimal.parse('18.50')).expression,
        '18.5',
      );
      expect(
        AmountCalculatorState.fromDecimal(Decimal.parse('42.75')).expression,
        '42.75',
      );
    });
  });
}
