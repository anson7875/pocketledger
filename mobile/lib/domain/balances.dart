import 'package:decimal/decimal.dart';

import 'money.dart';

/// Compute live Account balance via `initialBalance + inflows - outflows`.
Decimal calculateAccountBalance(
  Decimal initialBalance, {
  Decimal? inflows,
  Decimal? outflows,
}) {
  final qInitial = quantizeMoney(initialBalance);
  final qInflows = quantizeMoney(inflows ?? zeroMoney);
  final qOutflows = quantizeMoney(outflows ?? zeroMoney);
  return quantizeMoney(qInitial + qInflows - qOutflows);
}
