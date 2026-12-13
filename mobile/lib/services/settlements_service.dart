import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/errors.dart';
import '../domain/money.dart';
import '../domain/settlements.dart';
import 'groups_service.dart';

class SettlementRecordView {
  const SettlementRecordView({
    required this.id,
    required this.groupId,
    required this.fromMemberId,
    required this.fromMemberName,
    required this.toMemberId,
    required this.toMemberName,
    required this.amount,
    required this.currency,
    required this.settledOn,
    required this.note,
    required this.createdAt,
  });

  final int id;
  final int groupId;
  final int fromMemberId;
  final String fromMemberName;
  final int toMemberId;
  final String toMemberName;
  final Decimal amount;
  final String currency;
  final DateTime settledOn;
  final String note;
  final DateTime createdAt;
}

class GroupSettlementOverview {
  const GroupSettlementOverview({
    required this.groupId,
    required this.groupName,
    required this.currency,
    required this.totalSpent,
    required this.balances,
    required this.suggestedTransfers,
    required this.records,
    required this.summaryText,
  });

  final int groupId;
  final String groupName;
  final String currency;
  final Decimal totalSpent;
  final List<MemberBalance> balances;
  final List<SuggestedTransfer> suggestedTransfers;
  final List<SettlementRecordView> records;
  final String summaryText;
}

class SettlementsService {
  SettlementsService(this._db, this._groupsService);

  final AppDatabase _db;
  final GroupsService _groupsService;

  Future<GroupSettlementOverview> getGroupSettlements(int groupId) async {
    final detail = await _groupsService.getGroup(groupId);
    final memberTuples = [
      for (final m in detail.members) (m.id, m.name, m.isSelf),
    ];
    final memberNames = {
      for (final m in detail.members) m.id: m.name,
    };

    final expenseInputs = [
      for (final exp in detail.expenses)
        SettlementExpenseInput(
          payerMemberId: exp.payerMemberId,
          totalAmount: exp.totalAmount,
          splits: [
            for (final sp in exp.splits) (sp.memberId, sp.shareAmount),
          ],
        ),
    ];

    final recordRows = await (_db.select(_db.settlementRecords)
          ..where((t) => t.groupId.equals(groupId))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.settledOn),
            (t) => drift.OrderingTerm.desc(t.id),
          ]))
        .get();
    final settlementTuples = [
      for (final r in recordRows) (r.fromMemberId, r.toMemberId, r.amount),
    ];

    final balances = calculateNetBalances(
      members: memberTuples,
      expenses: expenseInputs,
      settlements: settlementTuples,
    );
    final plan = computeSettlementPlan(balances);
    final summary = formatSettlementSummary(
      groupName: detail.name,
      currency: detail.currency,
      totalSpent: detail.totalSpent,
      plan: plan,
    );

    return GroupSettlementOverview(
      groupId: detail.id,
      groupName: detail.name,
      currency: detail.currency,
      totalSpent: detail.totalSpent,
      balances: balances,
      suggestedTransfers: plan,
      records: [
        for (final rec in recordRows) _toRecordView(rec, memberNames),
      ],
      summaryText: summary,
    );
  }

  Future<SettlementRecordView> createSettlementRecord(
    int groupId, {
    required int fromMemberId,
    required int toMemberId,
    required Decimal amount,
    DateTime? settledOn,
    String note = '',
  }) async {
    final group = await (_db.select(_db.splitGroups)
          ..where((t) => t.id.equals(groupId)))
        .getSingleOrNull();
    if (group == null) {
      throw NotFoundError('找不到分帳群組（ID: $groupId）。');
    }
    if (fromMemberId == toMemberId) {
      throw const ValidationError('付款人與收款人不可為同一位成員。');
    }

    final fromMember = await _getMemberOrThrow(groupId, fromMemberId, '付款成員');
    final toMember = await _getMemberOrThrow(groupId, toMemberId, '收款成員');

    final qAmount = quantizeMoney(amount);
    if (qAmount <= zeroMoney) {
      throw const ValidationError('結算金額必須大於 0。');
    }

    final cleanedNote = note.trim();
    if (cleanedNote.length > 200) {
      throw const ValidationError('備註不可超過 200 個字元。');
    }

    final now = DateTime.now();
    final targetDate = settledOn != null
        ? DateTime(settledOn.year, settledOn.month, settledOn.day)
        : DateTime(now.year, now.month, now.day);

    final record = await _db.into(_db.settlementRecords).insertReturning(
          SettlementRecordsCompanion.insert(
            groupId: group.id,
            fromMemberId: fromMember.id,
            toMemberId: toMember.id,
            amount: qAmount,
            currency: drift.Value(group.currency),
            settledOn: targetDate,
            note: drift.Value(cleanedNote),
          ),
        );

    return _toRecordView(record, {
      fromMember.id: fromMember.name,
      toMember.id: toMember.name,
    });
  }

  Future<void> deleteSettlementRecord(int groupId, int settlementId) async {
    final record = await (_db.select(_db.settlementRecords)
          ..where(
            (t) => t.id.equals(settlementId) & t.groupId.equals(groupId),
          ))
        .getSingleOrNull();
    if (record == null) {
      throw NotFoundError('找不到結算紀錄（ID: $settlementId）。');
    }
    await (_db.delete(_db.settlementRecords)
          ..where((t) => t.id.equals(settlementId)))
        .go();
  }

  Future<GroupMember> _getMemberOrThrow(
    int groupId,
    int memberId,
    String label,
  ) async {
    final row = await (_db.select(_db.groupMembers)
          ..where((t) => t.id.equals(memberId) & t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到$label（ID: $memberId）。');
    }
    return row;
  }

  SettlementRecordView _toRecordView(
    SettlementRecord rec,
    Map<int, String> memberNames,
  ) {
    return SettlementRecordView(
      id: rec.id,
      groupId: rec.groupId,
      fromMemberId: rec.fromMemberId,
      fromMemberName: memberNames[rec.fromMemberId] ?? '',
      toMemberId: rec.toMemberId,
      toMemberName: memberNames[rec.toMemberId] ?? '',
      amount: rec.amount,
      currency: rec.currency,
      settledOn: rec.settledOn,
      note: rec.note,
      createdAt: rec.createdAt,
    );
  }
}
