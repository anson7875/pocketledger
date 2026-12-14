import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/shared_group.dart';
import '../domain/splitting.dart';
import 'fx_service.dart';

class GroupMemberView {
  const GroupMemberView({
    required this.id,
    required this.groupId,
    required this.name,
    required this.isSelf,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final int groupId;
  final String name;
  final bool isSelf;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class ExpenseSplitView {
  const ExpenseSplitView({
    required this.memberId,
    required this.memberName,
    required this.isSelf,
    required this.shareAmount,
    required this.shareWeight,
    this.originalShareAmount,
  });

  final int memberId;
  final String memberName;
  final bool isSelf;
  final Decimal shareAmount;
  final Decimal? shareWeight;
  final Decimal? originalShareAmount;
}

class GroupExpenseView {
  const GroupExpenseView({
    required this.id,
    required this.groupId,
    required this.syncUuid,
    required this.payerMemberId,
    required this.payerName,
    required this.description,
    required this.totalAmount,
    required this.currency,
    required this.fxRate,
    required this.groupAmount,
    required this.groupCurrency,
    required this.splitMode,
    required this.roundingMode,
    required this.occurredOn,
    required this.splits,
    required this.syncedTransactionId,
    required this.syncedAccountId,
    required this.syncedCategoryId,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final int groupId;
  final String syncUuid;
  final int payerMemberId;
  final String payerName;
  final String description;
  final Decimal totalAmount;
  final String currency;
  final Decimal fxRate;
  final Decimal groupAmount;
  final String groupCurrency;
  final SplitMode splitMode;
  final RoundingMode roundingMode;
  final DateTime occurredOn;
  final List<ExpenseSplitView> splits;
  final int? syncedTransactionId;
  final int? syncedAccountId;
  final int? syncedCategoryId;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class SplitGroupSummary {
  const SplitGroupSummary({
    required this.id,
    required this.name,
    required this.currency,
    required this.memberCount,
    required this.expenseCount,
    required this.totalSpent,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final String currency;
  final int memberCount;
  final int expenseCount;
  final Decimal totalSpent;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class SplitGroupDetail {
  const SplitGroupDetail({
    required this.id,
    required this.name,
    required this.currency,
    required this.members,
    required this.expenses,
    required this.totalSpent,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final String currency;
  final List<GroupMemberView> members;
  final List<GroupExpenseView> expenses;
  final Decimal totalSpent;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class GroupsService {
  GroupsService(this._db, this._fxService);

  final AppDatabase _db;
  final FxService _fxService;

  Future<List<SplitGroupSummary>> listGroups() async {
    final groups = await (_db.select(_db.splitGroups)
          ..orderBy([(t) => drift.OrderingTerm.desc(t.id)]))
        .get();
    if (groups.isEmpty) {
      return const [];
    }

    final memberRows = await _db.select(_db.groupMembers).get();
    final memberCounts = <int, int>{};
    for (final m in memberRows) {
      memberCounts[m.groupId] = (memberCounts[m.groupId] ?? 0) + 1;
    }

    final expenseRows = await _db.select(_db.groupExpenses).get();
    final expenseCounts = <int, int>{};
    final totalsByGroup = <int, Decimal>{};
    for (final exp in expenseRows) {
      expenseCounts[exp.groupId] = (expenseCounts[exp.groupId] ?? 0) + 1;
      totalsByGroup[exp.groupId] =
          (totalsByGroup[exp.groupId] ?? zeroMoney) + _effectiveGroupAmount(exp);
    }

    return [
      for (final g in groups)
        SplitGroupSummary(
          id: g.id,
          name: g.name,
          currency: g.currency,
          memberCount: memberCounts[g.id] ?? 0,
          expenseCount: expenseCounts[g.id] ?? 0,
          totalSpent: quantizeMoney(totalsByGroup[g.id] ?? zeroMoney),
          createdAt: g.createdAt,
          updatedAt: g.updatedAt,
        ),
    ];
  }

  Future<SplitGroupDetail> getGroup(int groupId) async {
    final group = await _getGroupRow(groupId);
    final members = await (_db.select(_db.groupMembers)
          ..where((t) => t.groupId.equals(groupId))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.isSelf),
            (t) => drift.OrderingTerm.asc(t.id),
          ]))
        .get();
    final membersById = {for (final m in members) m.id: m};

    final expenses = await (_db.select(_db.groupExpenses)
          ..where((t) => t.groupId.equals(groupId))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.occurredOn),
            (t) => drift.OrderingTerm.desc(t.id),
          ]))
        .get();

    var totalSpent = zeroMoney;
    for (final exp in expenses) {
      totalSpent += _effectiveGroupAmount(exp);
    }
    totalSpent = quantizeMoney(totalSpent);

    return SplitGroupDetail(
      id: group.id,
      name: group.name,
      currency: group.currency,
      members: [for (final m in members) _toMemberView(m)],
      expenses: await _hydrateExpenses(
        expenses,
        membersById,
        groupCurrency: group.currency,
      ),
      totalSpent: totalSpent,
      createdAt: group.createdAt,
      updatedAt: group.updatedAt,
    );
  }

  Future<SplitGroupDetail> createGroup({
    required String name,
    List<String> memberNames = const [],
    String selfName = '我',
    String currency = 'HKD',
  }) async {
    final cleanedName = _normalizeGroupName(name);
    final cleanedSelf = _normalizeMemberName(selfName);
    final cleanedCurrency = normalizeCurrency(currency);

    final seenNames = <String>{cleanedSelf};
    final cleanedFriends = <String>[];
    for (final rawMember in memberNames) {
      if (rawMember.trim().isEmpty) {
        continue;
      }
      final cleanedMember = _normalizeMemberName(rawMember);
      if (!seenNames.add(cleanedMember)) {
        throw ConflictError('成員名稱「$cleanedMember」重複。');
      }
      cleanedFriends.add(cleanedMember);
    }

    final groupId = await _db.transaction(() async {
      final group = await _db.into(_db.splitGroups).insertReturning(
            SplitGroupsCompanion.insert(
              name: cleanedName,
              currency: drift.Value(cleanedCurrency),
            ),
          );
      await _db.into(_db.groupMembers).insert(
            GroupMembersCompanion.insert(
              groupId: group.id,
              name: cleanedSelf,
              isSelf: const drift.Value(true),
            ),
          );
      for (final friend in cleanedFriends) {
        await _db.into(_db.groupMembers).insert(
              GroupMembersCompanion.insert(
                groupId: group.id,
                name: friend,
                isSelf: const drift.Value(false),
              ),
            );
      }
      return group.id;
    });

    return getGroup(groupId);
  }

  Future<SplitGroupDetail> renameGroup(int groupId, {required String name}) async {
    await _getGroupRow(groupId);
    final cleanedName = _normalizeGroupName(name);
    await (_db.update(_db.splitGroups)..where((t) => t.id.equals(groupId)))
        .write(
      SplitGroupsCompanion(
        name: drift.Value(cleanedName),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );
    return getGroup(groupId);
  }

  Future<void> deleteGroup(int groupId) async {
    await _getGroupRow(groupId);
    await _db.transaction(() async {
      final expRows = await (_db.select(_db.groupExpenses)
            ..where((t) => t.groupId.equals(groupId)))
          .get();
      final expIds = [for (final e in expRows) e.id];
      if (expIds.isNotEmpty) {
        await (_db.delete(_db.transactions)
              ..where((t) => t.sourceGroupExpenseId.isIn(expIds)))
            .go();
        await (_db.delete(_db.expenseSplits)
              ..where((t) => t.groupExpenseId.isIn(expIds)))
            .go();
      }
      await (_db.delete(_db.settlementRecords)
            ..where((t) => t.groupId.equals(groupId)))
          .go();
      await (_db.delete(_db.groupExpenses)
            ..where((t) => t.groupId.equals(groupId)))
          .go();
      await (_db.delete(_db.groupMembers)
            ..where((t) => t.groupId.equals(groupId)))
          .go();
      await (_db.delete(_db.splitGroups)..where((t) => t.id.equals(groupId)))
          .go();
    });
  }

  Future<GroupMemberView> addMember(
    int groupId, {
    required String name,
  }) async {
    await _getGroupRow(groupId);
    final cleanedName = _normalizeMemberName(name);
    final existing = await (_db.select(_db.groupMembers)
          ..where((t) => t.groupId.equals(groupId) & t.name.equals(cleanedName)))
        .getSingleOrNull();
    if (existing != null) {
      throw ConflictError('成員「$cleanedName」已存在於此群組。');
    }

    final row = await _db.into(_db.groupMembers).insertReturning(
          GroupMembersCompanion.insert(
            groupId: groupId,
            name: cleanedName,
            isSelf: const drift.Value(false),
          ),
        );
    return _toMemberView(row);
  }

  Future<GroupMemberView> renameMember(
    int groupId,
    int memberId, {
    required String name,
  }) async {
    await _getMemberRow(groupId, memberId);
    final cleanedName = _normalizeMemberName(name);
    final dup = await (_db.select(_db.groupMembers)
          ..where(
            (t) =>
                t.groupId.equals(groupId) &
                t.name.equals(cleanedName) &
                t.id.equals(memberId).not(),
          ))
        .getSingleOrNull();
    if (dup != null) {
      throw ConflictError('成員「$cleanedName」已存在於此群組。');
    }

    await (_db.update(_db.groupMembers)..where((t) => t.id.equals(memberId)))
        .write(
      GroupMembersCompanion(
        name: drift.Value(cleanedName),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );
    final refreshed = await _getMemberRow(groupId, memberId);
    return _toMemberView(refreshed);
  }

  Future<void> deleteMember(int groupId, int memberId) async {
    final member = await _getMemberRow(groupId, memberId);
    if (member.isSelf) {
      throw const ValidationError('無法刪除群組內的「我」成員，僅可修改名稱。');
    }

    final inUseAsPayer = await (_db.select(_db.groupExpenses)
          ..where((t) => t.payerMemberId.equals(memberId))
          ..limit(1))
        .getSingleOrNull();
    final inUseInSplit = await (_db.select(_db.expenseSplits)
          ..where((t) => t.memberId.equals(memberId))
          ..limit(1))
        .getSingleOrNull();
    final inUseInSettlement = await (_db.select(_db.settlementRecords)
          ..where(
            (t) =>
                t.fromMemberId.equals(memberId) | t.toMemberId.equals(memberId),
          )
          ..limit(1))
        .getSingleOrNull();

    if (inUseAsPayer != null ||
        inUseInSplit != null ||
        inUseInSettlement != null) {
      throw const ResourceInUseError('此成員已有分帳或結算紀錄，無法刪除。');
    }

    await (_db.delete(_db.groupMembers)..where((t) => t.id.equals(memberId)))
        .go();
  }

  Future<GroupExpenseView> createGroupExpense(
    int groupId, {
    required int payerMemberId,
    required String description,
    required Decimal totalAmount,
    required SplitMode splitMode,
    RoundingMode roundingMode = RoundingMode.integer,
    required List<SplitInput> splits,
    DateTime? occurredOn,
    String? currency,
    Decimal? fxRate,
    Decimal? groupAmount,
    bool syncPersonalShare = false,
    int? personalAccountId,
    int? personalCategoryId,
    String baseCurrency = 'HKD',
  }) async {
    final group = await _getGroupRow(groupId);
    final cleanedDesc = _normalizeDescription(description);
    final membersById = await _validateGroupParticipants(
      groupId,
      payerMemberId,
      splits,
    );

    final targetCurrency =
        currency != null ? normalizeCurrency(currency) : group.currency;
    final now = DateTime.now();
    final txDate = occurredOn != null
        ? DateTime(occurredOn.year, occurredOn.month, occurredOn.day)
        : DateTime(now.year, now.month, now.day);

    Decimal? effectiveFxRate = fxRate;
    if (targetCurrency != group.currency &&
        effectiveFxRate == null &&
        groupAmount == null) {
      effectiveFxRate = await _fxService.resolveRate(
        fromCurrency: targetCurrency,
        toCurrency: group.currency,
        asOfDate: txDate,
      );
    }

    final result = calculateMultiCurrencyExpenseSplits(
      totalAmount: totalAmount,
      expenseCurrency: targetCurrency,
      groupCurrency: group.currency,
      payerMemberId: payerMemberId,
      splitMode: splitMode,
      roundingMode: roundingMode,
      participants: splits,
      fxRate: effectiveFxRate,
      groupAmount: groupAmount,
    );

    final expense = await _db.transaction(() async {
      final inserted = await _db.into(_db.groupExpenses).insertReturning(
            GroupExpensesCompanion.insert(
              groupId: group.id,
              payerMemberId: payerMemberId,
              description: cleanedDesc,
              totalAmount: result.totalAmount,
              currency: drift.Value(result.expenseCurrency),
              fxRate: drift.Value(result.fxRate),
              groupAmount: drift.Value(result.groupAmount),
              splitMode: splitMode.value,
              roundingMode: drift.Value(roundingMode.value),
              occurredOn: txDate,
              syncUuid: drift.Value(generateUuidV4()),
            ),
          );

      for (final p in splits) {
        await _db.into(_db.expenseSplits).insert(
              ExpenseSplitsCompanion.insert(
                groupExpenseId: inserted.id,
                memberId: p.memberId,
                shareAmount: result.groupSplits[p.memberId]!,
                shareWeight: drift.Value(
                  splitMode == SplitMode.shares && p.shares != null
                      ? quantizeMoney(p.shares!)
                      : null,
                ),
                originalShareAmount: drift.Value(
                  result.originalSplits?[p.memberId],
                ),
              ),
            );
      }

      await _syncPersonalShareTransaction(
        expense: inserted,
        groupCurrency: group.currency,
        membersById: membersById,
        computedAmounts: result.groupSplits,
        syncPersonalShare: syncPersonalShare,
        personalAccountId: personalAccountId,
        personalCategoryId: personalCategoryId,
        baseCurrency: baseCurrency,
      );

      return inserted;
    });

    final hydrated = await _hydrateExpenses(
      [expense],
      membersById,
      groupCurrency: group.currency,
    );
    return hydrated.first;
  }

  Future<GroupExpenseView> updateGroupExpense(
    int groupId,
    int expenseId, {
    int? payerMemberId,
    String? description,
    Decimal? totalAmount,
    SplitMode? splitMode,
    RoundingMode? roundingMode,
    List<SplitInput>? splits,
    DateTime? occurredOn,
    String? currency,
    Decimal? fxRate,
    Decimal? groupAmount,
    bool? syncPersonalShare,
    int? personalAccountId,
    int? personalCategoryId,
    String baseCurrency = 'HKD',
  }) async {
    final group = await _getGroupRow(groupId);
    final existing = await _getExpenseRow(groupId, expenseId);
    final targetPayer = payerMemberId ?? existing.payerMemberId;
    final targetDesc = description != null
        ? _normalizeDescription(description)
        : existing.description;
    final targetTotal =
        totalAmount != null ? quantizeMoney(totalAmount) : existing.totalAmount;
    final targetCurrency =
        currency != null ? normalizeCurrency(currency) : existing.currency;
    final targetMode = splitMode ?? SplitMode.fromValue(existing.splitMode);
    final targetRounding =
        roundingMode ?? RoundingMode.fromValue(existing.roundingMode);
    final targetDate = occurredOn != null
        ? DateTime(occurredOn.year, occurredOn.month, occurredOn.day)
        : existing.occurredOn;

    final List<SplitInput> targetParticipants;
    if (splits == null) {
      final existingSplits = await (_db.select(_db.expenseSplits)
            ..where((t) => t.groupExpenseId.equals(existing.id))
            ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
          .get();
      targetParticipants = [
        for (final row in existingSplits)
          SplitInput(
            memberId: row.memberId,
            exactAmount: row.originalShareAmount ?? row.shareAmount,
            shares: row.shareWeight,
          ),
      ];
    } else {
      targetParticipants = splits;
    }

    final membersById = await _validateGroupParticipants(
      groupId,
      targetPayer,
      targetParticipants,
    );

    final Decimal? effectiveFxRate;
    final Decimal? effectiveGroupAmount;
    if (targetCurrency == group.currency) {
      effectiveFxRate = fxRate;
      effectiveGroupAmount = groupAmount;
    } else if (groupAmount != null) {
      effectiveFxRate = null;
      effectiveGroupAmount = groupAmount;
    } else if (fxRate != null) {
      effectiveFxRate = fxRate;
      effectiveGroupAmount = null;
    } else if (targetCurrency == existing.currency) {
      if (targetTotal == quantizeMoney(existing.totalAmount) &&
          existing.groupAmount != null) {
        effectiveFxRate = null;
        effectiveGroupAmount = existing.groupAmount;
      } else {
        effectiveFxRate = existing.fxRate;
        effectiveGroupAmount = null;
      }
    } else {
      effectiveFxRate = await _fxService.resolveRate(
        fromCurrency: targetCurrency,
        toCurrency: group.currency,
        asOfDate: targetDate,
      );
      effectiveGroupAmount = null;
    }

    final result = calculateMultiCurrencyExpenseSplits(
      totalAmount: targetTotal,
      expenseCurrency: targetCurrency,
      groupCurrency: group.currency,
      payerMemberId: targetPayer,
      splitMode: targetMode,
      roundingMode: targetRounding,
      participants: targetParticipants,
      fxRate: effectiveFxRate,
      groupAmount: effectiveGroupAmount,
    );

    final refreshed = await _db.transaction(() async {
      await (_db.update(_db.groupExpenses)
            ..where((t) => t.id.equals(existing.id)))
          .write(
        GroupExpensesCompanion(
          payerMemberId: drift.Value(targetPayer),
          description: drift.Value(targetDesc),
          totalAmount: drift.Value(result.totalAmount),
          currency: drift.Value(result.expenseCurrency),
          fxRate: drift.Value(result.fxRate),
          groupAmount: drift.Value(result.groupAmount),
          splitMode: drift.Value(targetMode.value),
          roundingMode: drift.Value(targetRounding.value),
          occurredOn: drift.Value(targetDate),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );

      await (_db.delete(_db.expenseSplits)
            ..where((t) => t.groupExpenseId.equals(existing.id)))
          .go();

      for (final p in targetParticipants) {
        await _db.into(_db.expenseSplits).insert(
              ExpenseSplitsCompanion.insert(
                groupExpenseId: existing.id,
                memberId: p.memberId,
                shareAmount: result.groupSplits[p.memberId]!,
                shareWeight: drift.Value(
                  targetMode == SplitMode.shares && p.shares != null
                      ? quantizeMoney(p.shares!)
                      : null,
                ),
                originalShareAmount: drift.Value(
                  result.originalSplits?[p.memberId],
                ),
              ),
            );
      }

      final updatedRow = await _getExpenseRow(groupId, existing.id);
      await _syncPersonalShareTransaction(
        expense: updatedRow,
        groupCurrency: group.currency,
        membersById: membersById,
        computedAmounts: result.groupSplits,
        syncPersonalShare: syncPersonalShare,
        personalAccountId: personalAccountId,
        personalCategoryId: personalCategoryId,
        baseCurrency: baseCurrency,
      );
      return updatedRow;
    });

    final hydrated = await _hydrateExpenses(
      [refreshed],
      membersById,
      groupCurrency: group.currency,
    );
    return hydrated.first;
  }

  Future<void> deleteGroupExpense(int groupId, int expenseId) async {
    final existing = await _getExpenseRow(groupId, expenseId);
    await _db.transaction(() async {
      await (_db.delete(_db.transactions)
            ..where((t) => t.sourceGroupExpenseId.equals(existing.id)))
          .go();
      await (_db.delete(_db.expenseSplits)
            ..where((t) => t.groupExpenseId.equals(existing.id)))
          .go();
      await (_db.delete(_db.groupExpenses)
            ..where((t) => t.id.equals(existing.id)))
          .go();
    });
  }

  Future<SplitGroup> _getGroupRow(int groupId) async {
    final row = await (_db.select(_db.splitGroups)
          ..where((t) => t.id.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到分帳群組（ID: $groupId）。');
    }
    return row;
  }

  Future<GroupMember> _getMemberRow(int groupId, int memberId) async {
    final row = await (_db.select(_db.groupMembers)
          ..where((t) => t.id.equals(memberId) & t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到群組成員（ID: $memberId）。');
    }
    return row;
  }

  Future<GroupExpense> _getExpenseRow(int groupId, int expenseId) async {
    final row = await (_db.select(_db.groupExpenses)
          ..where((t) => t.id.equals(expenseId) & t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到群組消費（ID: $expenseId）。');
    }
    return row;
  }

  Future<Map<int, GroupMember>> _validateGroupParticipants(
    int groupId,
    int payerMemberId,
    List<SplitInput> participants,
  ) async {
    final members = await (_db.select(_db.groupMembers)
          ..where((t) => t.groupId.equals(groupId)))
        .get();
    final membersById = {for (final m in members) m.id: m};
    if (!membersById.containsKey(payerMemberId)) {
      throw const ValidationError('付款人必須為此群組的成員。');
    }
    for (final p in participants) {
      if (!membersById.containsKey(p.memberId)) {
        throw const ValidationError('分帳成員必須為此群組的成員。');
      }
    }
    return membersById;
  }

  Decimal _effectiveGroupAmount(GroupExpense exp) =>
      quantizeMoney(exp.groupAmount ?? exp.totalAmount);

  Future<List<GroupExpenseView>> _hydrateExpenses(
    List<GroupExpense> expenses,
    Map<int, GroupMember> membersById, {
    required String groupCurrency,
  }) async {
    if (expenses.isEmpty) {
      return const [];
    }
    final expenseIds = [for (final e in expenses) e.id];
    final splitRows = await (_db.select(_db.expenseSplits)
          ..where((t) => t.groupExpenseId.isIn(expenseIds))
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    final splitsByExpense = <int, List<ExpenseSplitView>>{};
    for (final split in splitRows) {
      final member = membersById[split.memberId];
      splitsByExpense.putIfAbsent(split.groupExpenseId, () => []).add(
            ExpenseSplitView(
              memberId: split.memberId,
              memberName: member?.name ?? '',
              isSelf: member?.isSelf ?? false,
              shareAmount: split.shareAmount,
              shareWeight: split.shareWeight,
              originalShareAmount: split.originalShareAmount,
            ),
          );
    }

    final syncedRows = await (_db.select(_db.transactions)
          ..where((t) => t.sourceGroupExpenseId.isIn(expenseIds)))
        .get();
    final syncedByExpense = <int, Transaction>{
      for (final tx in syncedRows)
        if (tx.sourceGroupExpenseId != null) tx.sourceGroupExpenseId!: tx,
    };

    return [
      for (final exp in expenses)
        () {
          final payer = membersById[exp.payerMemberId];
          final syncTx = syncedByExpense[exp.id];
          return GroupExpenseView(
            id: exp.id,
            groupId: exp.groupId,
            syncUuid: exp.syncUuid,
            payerMemberId: exp.payerMemberId,
            payerName: payer?.name ?? '',
            description: exp.description,
            totalAmount: exp.totalAmount,
            currency: exp.currency,
            fxRate: quantizeRate(exp.fxRate),
            groupAmount: _effectiveGroupAmount(exp),
            groupCurrency: groupCurrency,
            splitMode: SplitMode.fromValue(exp.splitMode),
            roundingMode: RoundingMode.fromValue(exp.roundingMode),
            occurredOn: exp.occurredOn,
            splits: splitsByExpense[exp.id] ?? const [],
            syncedTransactionId: syncTx?.id,
            syncedAccountId: syncTx?.accountId,
            syncedCategoryId: syncTx?.categoryId,
            createdAt: exp.createdAt,
            updatedAt: exp.updatedAt,
          );
        }(),
    ];
  }

  Future<void> _syncPersonalShareTransaction({
    required GroupExpense expense,
    required String groupCurrency,
    required Map<int, GroupMember> membersById,
    required Map<int, Decimal> computedAmounts,
    required bool? syncPersonalShare,
    required int? personalAccountId,
    required int? personalCategoryId,
    required String baseCurrency,
  }) async {
    final existingTx = await (_db.select(_db.transactions)
          ..where((t) => t.sourceGroupExpenseId.equals(expense.id)))
        .getSingleOrNull();

    final syncEnabled = syncPersonalShare ?? (existingTx != null);
    GroupMember? selfMember;
    for (final m in membersById.values) {
      if (m.isSelf) {
        selfMember = m;
        break;
      }
    }
    final selfShare =
        selfMember != null ? (computedAmounts[selfMember.id] ?? zeroMoney) : zeroMoney;

    if (!syncEnabled || selfShare <= zeroMoney) {
      if (existingTx != null) {
        await (_db.delete(_db.transactions)
              ..where((t) => t.id.equals(existingTx.id)))
            .go();
      }
      return;
    }

    final targetAccountId = personalAccountId ?? existingTx?.accountId;
    final targetCategoryId = personalCategoryId ?? existingTx?.categoryId;
    final account = await _resolveSyncAccount(targetAccountId);
    final category = await _resolveSyncCategory(targetCategoryId);
    final rawNote = '[分帳] ${expense.description}';
    final noteText = rawNote.length > 200 ? rawNote.substring(0, 200) : rawNote;

    final normGroupCur = normalizeCurrency(groupCurrency);
    final normBase = normalizeCurrency(baseCurrency);
    final Decimal fxRate;
    final Decimal baseAmount;
    if (normGroupCur == normBase) {
      fxRate = oneRate;
      baseAmount = selfShare;
    } else {
      fxRate = await _fxService.resolveRate(
        fromCurrency: normGroupCur,
        toCurrency: normBase,
        asOfDate: expense.occurredOn,
      );
      baseAmount = convertAmount(selfShare, fxRate);
    }

    if (existingTx == null) {
      await _db.into(_db.transactions).insert(
            TransactionsCompanion.insert(
              transactionType: TransactionType.expense.value,
              accountId: account.id,
              toAccountId: const drift.Value(null),
              categoryId: drift.Value(category.id),
              amount: selfShare,
              currency: drift.Value(normGroupCur),
              fxRate: drift.Value(fxRate),
              baseAmount: drift.Value(baseAmount),
              occurredOn: expense.occurredOn,
              note: drift.Value(noteText),
              sourceGroupExpenseId: drift.Value(expense.id),
            ),
          );
    } else {
      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(existingTx.id)))
          .write(
        TransactionsCompanion(
          transactionType: drift.Value(TransactionType.expense.value),
          accountId: drift.Value(account.id),
          toAccountId: const drift.Value(null),
          categoryId: drift.Value(category.id),
          amount: drift.Value(selfShare),
          currency: drift.Value(normGroupCur),
          fxRate: drift.Value(fxRate),
          baseAmount: drift.Value(baseAmount),
          occurredOn: drift.Value(expense.occurredOn),
          note: drift.Value(noteText),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );
    }
  }

  Future<Account> _resolveSyncAccount(int? personalAccountId) async {
    if (personalAccountId != null) {
      final account = await (_db.select(_db.accounts)
            ..where((t) => t.id.equals(personalAccountId)))
          .getSingleOrNull();
      if (account == null) {
        throw NotFoundError('找不到個人帳戶（ID: $personalAccountId）。');
      }
      if (account.isArchived) {
        throw const ValidationError('已封存的個人帳戶無法接收同步分帳支出。');
      }
      return account;
    }

    final fallback = await (_db.select(_db.accounts)
          ..where((t) => t.isArchived.equals(false))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.isDefault),
            (t) => drift.OrderingTerm.asc(t.id),
          ])
          ..limit(1))
        .getSingleOrNull();
    if (fallback == null) {
      throw const ValidationError('找不到可用的個人帳戶以同步個人份額，請先建立未封存帳戶。');
    }
    return fallback;
  }

  Future<Category> _resolveSyncCategory(int? personalCategoryId) async {
    if (personalCategoryId != null) {
      final category = await (_db.select(_db.categories)
            ..where((t) => t.id.equals(personalCategoryId)))
          .getSingleOrNull();
      if (category == null) {
        throw NotFoundError('找不到支出分類（ID: $personalCategoryId）。');
      }
      if (category.isArchived) {
        throw const ValidationError('已封存的分類無法用於同步分帳支出。');
      }
      if (category.categoryType != CategoryType.expense.value) {
        throw const ValidationError('同步個人份額只能使用支出分類。');
      }
      return category;
    }

    final preferred = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(CategoryType.expense.value) &
                t.isArchived.equals(false) &
                t.name.equals('其他'),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)])
          ..limit(1))
        .getSingleOrNull();
    if (preferred != null) {
      return preferred;
    }

    final fallback = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(CategoryType.expense.value) &
                t.isArchived.equals(false),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)])
          ..limit(1))
        .getSingleOrNull();
    if (fallback == null) {
      throw const ValidationError('找不到可用的支出分類以同步個人份額。');
    }
    return fallback;
  }

  GroupMemberView _toMemberView(GroupMember m) {
    return GroupMemberView(
      id: m.id,
      groupId: m.groupId,
      name: m.name,
      isSelf: m.isSelf,
      createdAt: m.createdAt,
      updatedAt: m.updatedAt,
    );
  }

  String _normalizeGroupName(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('群組名稱不可為空。');
    }
    if (cleaned.length > 80) {
      throw const ValidationError('群組名稱不可超過 80 個字元。');
    }
    return cleaned;
  }

  String _normalizeMemberName(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('成員名稱不可為空。');
    }
    if (cleaned.length > 60) {
      throw const ValidationError('成員名稱不可超過 60 個字元。');
    }
    return cleaned;
  }

  String _normalizeDescription(String description) {
    final cleaned = description.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('消費項目說明不可為空。');
    }
    if (cleaned.length > 200) {
      throw const ValidationError('消費項目說明不可超過 200 個字元。');
    }
    return cleaned;
  }
}
