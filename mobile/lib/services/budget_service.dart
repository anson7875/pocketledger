import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/errors.dart';
import '../domain/money.dart';

class BudgetService {
  BudgetService(this._db);

  final AppDatabase _db;

  static const String monthlyBudgetKey = 'monthly_budget';

  Future<Decimal?> getMonthlyBudget() async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(monthlyBudgetKey)))
        .getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) {
      return null;
    }
    try {
      final parsed = quantizeMoney(row.value);
      return parsed > zeroMoney ? parsed : null;
    } on Object {
      return null;
    }
  }

  Future<Decimal> setMonthlyBudget(Object amount) async {
    final Decimal parsed;
    try {
      parsed = quantizeMoney(amount);
    } on Object {
      throw const ValidationError('每月預算必須為有效正數金額。');
    }
    if (parsed <= zeroMoney) {
      throw const ValidationError('每月預算必須大於 0。');
    }

    await _db.into(_db.appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: monthlyBudgetKey,
            value: formatMoneyString(parsed),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    return parsed;
  }

  Future<void> clearMonthlyBudget() async {
    await (_db.delete(_db.appSettings)
          ..where((t) => t.key.equals(monthlyBudgetKey)))
        .go();
  }
}
