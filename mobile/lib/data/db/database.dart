import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/shared_group.dart';
import 'converters.dart';
import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    Accounts,
    Categories,
    MerchantCategoryRules,
    SplitGroups,
    GroupMembers,
    GroupExpenses,
    ExpenseSplits,
    SettlementRecords,
    RecurringRules,
    ExchangeRates,
    Transactions,
    AppSettings,
    GroupShareLinks,
    SubscribedSharedGroups,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(groupExpenses, groupExpenses.syncUuid);
            await m.addColumn(
              transactions,
              transactions.sourceSharedExpenseKey,
            );
            await m.createTable(groupShareLinks);
            await m.createTable(subscribedSharedGroups);
            final existingExpenses = await select(groupExpenses).get();
            for (final exp in existingExpenses) {
              if (exp.syncUuid.trim().isEmpty) {
                await (update(groupExpenses)..where((t) => t.id.equals(exp.id)))
                    .write(
                  GroupExpensesCompanion(syncUuid: Value(generateUuidV4())),
                );
              }
            }
          }
          if (from < 3) {
            await m.addColumn(groupExpenses, groupExpenses.fxRate);
            await m.addColumn(groupExpenses, groupExpenses.groupAmount);
            await m.addColumn(
              expenseSplits,
              expenseSplits.originalShareAmount,
            );
            await customStatement(
              'UPDATE group_expenses SET group_amount = total_amount '
              'WHERE group_amount IS NULL',
            );
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'pocketledger.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
