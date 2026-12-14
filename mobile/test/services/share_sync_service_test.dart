import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/data/db/database.dart';
import 'package:pocketledger_mobile/data/share_api/share_api_client.dart';
import 'package:pocketledger_mobile/domain/enums.dart';
import 'package:pocketledger_mobile/domain/errors.dart';
import 'package:pocketledger_mobile/domain/money.dart';
import 'package:pocketledger_mobile/domain/splitting.dart';
import 'package:pocketledger_mobile/services/accounts_service.dart';
import 'package:pocketledger_mobile/services/backup_service.dart';
import 'package:pocketledger_mobile/services/categories_service.dart';
import 'package:pocketledger_mobile/services/fx_service.dart';
import 'package:pocketledger_mobile/services/groups_service.dart';
import 'package:pocketledger_mobile/services/settlements_service.dart';
import 'package:pocketledger_mobile/services/share_sync_service.dart';
import 'package:pocketledger_mobile/services/transactions_service.dart';

class _FakeCloudRecord {
  _FakeCloudRecord({
    required this.shareId,
    required this.editToken,
    required this.ciphertext,
    required this.iv,
    required this.version,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String shareId;
  final String editToken;
  String ciphertext;
  String iv;
  int version;
  DateTime updatedAt;
  DateTime? expiresAt;
}

class _InMemoryShareApiClient implements ShareApiClient {
  final Map<String, _FakeCloudRecord> records = {};
  int _seq = 0;
  bool offline = false;

  void _checkOnline() {
    if (offline) {
      throw const ValidationError('離線模擬：無法連線雲端分享伺服器。');
    }
  }

  @override
  Future<bool> checkHealth(String serverBaseUrl) async {
    return !offline;
  }

  @override
  Future<RemoteShareCreated> createShare({
    required String serverBaseUrl,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
  }) async {
    _checkOnline();
    _seq += 1;
    final shareId = 'share_test_$_seq'.padRight(12, '0');
    final editToken = 'token_secret_$_seq';
    final now = DateTime.now().toUtc();
    final expiresAt =
        expiresInDays != null ? now.add(Duration(days: expiresInDays)) : null;
    records[shareId] = _FakeCloudRecord(
      shareId: shareId,
      editToken: editToken,
      ciphertext: ciphertext,
      iv: iv,
      version: 1,
      updatedAt: now,
      expiresAt: expiresAt,
    );
    return RemoteShareCreated(
      shareId: shareId,
      editToken: editToken,
      version: 1,
      updatedAt: now,
      expiresAt: expiresAt,
    );
  }

  @override
  Future<RemoteShareFetched> getShare({
    required String serverBaseUrl,
    required String shareId,
  }) async {
    _checkOnline();
    final rec = records[shareId];
    if (rec == null) {
      throw const NotFoundError('找不到此唯讀分享連結。');
    }
    return RemoteShareFetched(
      shareId: rec.shareId,
      ciphertext: rec.ciphertext,
      iv: rec.iv,
      version: rec.version,
      updatedAt: rec.updatedAt,
      expiresAt: rec.expiresAt,
    );
  }

  @override
  Future<RemoteShareUpdated> updateShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
    bool updateExpiry = false,
  }) async {
    _checkOnline();
    final rec = records[shareId];
    if (rec == null) {
      throw const NotFoundError('找不到此分享連結。');
    }
    if (rec.editToken != editToken) {
      throw const ConflictError('無權修改。');
    }
    rec.ciphertext = ciphertext;
    rec.iv = iv;
    rec.version += 1;
    rec.updatedAt = DateTime.now().toUtc();
    if (updateExpiry) {
      rec.expiresAt = expiresInDays != null
          ? rec.updatedAt.add(Duration(days: expiresInDays))
          : null;
    }
    return RemoteShareUpdated(
      shareId: rec.shareId,
      version: rec.version,
      updatedAt: rec.updatedAt,
      expiresAt: rec.expiresAt,
    );
  }

  @override
  Future<void> deleteShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
  }) async {
    _checkOnline();
    final rec = records[shareId];
    if (rec == null) {
      return;
    }
    if (rec.editToken != editToken) {
      throw const ConflictError('無權停用。');
    }
    records.remove(shareId);
  }
}

Future<({
  AppDatabase db,
  FxService fx,
  AccountsService accounts,
  CategoriesService categories,
  GroupsService groups,
  SettlementsService settlements,
  TransactionsService txs,
  BackupService backup,
  ShareSyncService shareSync,
})> _buildNode(ShareApiClient api) async {
  final db = AppDatabase(NativeDatabase.memory());
  final fx = FxService(db);
  final categories = CategoriesService(db);
  final accounts = AccountsService(db, fx);
  await categories.seedDefaultCategories();
  await fx.seedDefaultExchangeRates(baseCurrency: 'HKD');
  await accounts.seedStarterAccountIfEmpty(defaultCurrency: 'HKD');
  final groups = GroupsService(db, fx);
  final settlements = SettlementsService(db, groups);
  final txs = TransactionsService(db, fx);
  final backup = BackupService(db);
  final shareSync = ShareSyncService(db, api, groups, settlements, fx);
  return (
    db: db,
    fx: fx,
    accounts: accounts,
    categories: categories,
    groups: groups,
    settlements: settlements,
    txs: txs,
    backup: backup,
    shareSync: shareSync,
  );
}

void main() {
  test(
      'Host enable, offline pending recovery, friend E2EE subscribe, and idempotent personal share sync',
      () async {
    final cloud = _InMemoryShareApiClient();
    final host = await _buildNode(cloud);
    final friend = await _buildNode(cloud);
    addTearDown(() async {
      await host.db.close();
      await friend.db.close();
    });

    // Host creates group with self='我' and friend='小明'
    final group = await host.groups.createGroup(
      name: '東京賞楓',
      selfName: '我',
      memberNames: const ['小明'],
      currency: 'HKD',
    );
    final hostId = group.members.firstWhere((m) => m.isSelf).id;
    final mingId = group.members.firstWhere((m) => m.name == '小明').id;

    final exp1 = await host.groups.createGroupExpense(
      group.id,
      payerMemberId: hostId,
      description: '一蘭拉麵',
      totalAmount: Decimal.parse('300.00'),
      splitMode: SplitMode.equal,
      splits: [SplitInput(memberId: hostId), SplitInput(memberId: mingId)],
      occurredOn: DateTime(2026, 12, 9),
    );
    expect(exp1.syncUuid, isNotEmpty);

    // Host enables share link with hostDisplayName='Anson'
    final shareLink = await host.shareSync.enableGroupShare(
      group.id,
      hostDisplayName: 'Anson',
      expiresInDays: 30,
    );
    expect(shareLink.pendingSync, isFalse);
    expect(shareLink.expiresAt, isNotNull);

    // Cloud stores ciphertext only (never plaintext group/member names)
    final stored = cloud.records[shareLink.shareId]!;
    expect(stored.ciphertext.contains('東京賞楓'), isFalse);

    // Friend subscribes via deep link wrapper & claims '小明'
    final deepUrl =
        'pocketledger://share?url=${Uri.encodeComponent(shareLink.shareUrl)}';
    final sub = await friend.shareSync.subscribeToShareUrl(deepUrl);
    expect(sub.summary.groupName, '東京賞楓');
    expect(sub.snapshot.members.first.name, 'Anson');
    expect(sub.suggestedTransfers.single.fromMemberName, '小明');
    expect(sub.suggestedTransfers.single.toMemberName, 'Anson');
    expect(sub.suggestedTransfers.single.amount, Decimal.parse('150.00'));

    // Friend enables autoSyncPersonalShare -> idempotently writes [分帳] expense
    await friend.shareSync.updateSubscriptionSettings(
      sub.summary.id,
      claimedMemberId: mingId,
      autoSyncPersonalShare: true,
    );
    var friendTxs = await friend.txs.listTransactions();
    expect(friendTxs.length, 1);
    expect(friendTxs.single.amount, Decimal.parse('150.00'));
    expect(friendTxs.single.note, '[分帳] 東京賞楓 - 一蘭拉麵');

    // Host edits offline -> pendingSync marks true, then recovers when online
    await host.groups.updateGroupExpense(
      group.id,
      exp1.id,
      totalAmount: Decimal.parse('400.00'),
    );
    final exp2 = await host.groups.createGroupExpense(
      group.id,
      payerMemberId: hostId,
      description: '築地壽司',
      totalAmount: Decimal.parse('200.00'),
      splitMode: SplitMode.equal,
      splits: [SplitInput(memberId: hostId), SplitInput(memberId: mingId)],
      occurredOn: DateTime(2026, 12, 9),
    );
    cloud.offline = true;
    await host.shareSync.markGroupSharePendingAndSync(group.id);
    final pendingView = await host.shareSync.getGroupShareLink(group.id);
    expect(pendingView!.pendingSync, isTrue);
    expect(pendingView.lastError, isNotEmpty);

    cloud.offline = false;
    final recovered = await host.shareSync.syncAllPendingHostShares();
    expect(recovered, 1);
    final syncedView = await host.shareSync.getGroupShareLink(group.id);
    expect(syncedView!.pendingSync, isFalse);

    // Friend refreshes -> exp1 updated to 200, exp2 inserted as 100 (no duplicate!)
    await friend.shareSync.refreshSubscription(sub.summary.id);
    friendTxs = await friend.txs.listTransactions();
    expect(friendTxs.length, 2);
    final amounts = {for (final t in friendTxs) t.note: t.amount};
    expect(amounts['[分帳] 東京賞楓 - 一蘭拉麵'], Decimal.parse('200.00'));
    expect(amounts['[分帳] 東京賞楓 - 築地壽司'], Decimal.parse('100.00'));

    // Host deletes exp2 & syncs -> friend refreshes -> exp2 removed cleanly
    await host.groups.deleteGroupExpense(group.id, exp2.id);
    await host.shareSync.markGroupSharePendingAndSync(group.id);
    await friend.shareSync.refreshSubscription(sub.summary.id);
    friendTxs = await friend.txs.listTransactions();
    expect(friendTxs.length, 1);
    expect(friendTxs.single.note, '[分帳] 東京賞楓 - 一蘭拉麵');

    // v1 JSON backup must NEVER leak edit_token, encryption_key, or subscriptions
    final hostBackupJson = await host.backup.exportBackupJson();
    expect(hostBackupJson, isNot(contains(shareLink.encryptionKey)));
    expect(hostBackupJson, isNot(contains(stored.editToken)));
    expect(hostBackupJson, isNot(contains('group_share_links')));

    // Regenerate invalidates old link; revoke deletes cloud ciphertext
    final regenLink = await host.shareSync.regenerateGroupShare(group.id);
    expect(regenLink.shareId, isNot(shareLink.shareId));
    expect(cloud.records.containsKey(shareLink.shareId), isFalse);
    await expectLater(
      friend.shareSync.refreshSubscription(sub.summary.id),
      throwsA(isA<NotFoundError>()),
    );

    await host.shareSync.revokeGroupShare(group.id);
    expect(await host.shareSync.getGroupShareLink(group.id), isNull);
    expect(cloud.records.containsKey(regenLink.shareId), isFalse);
  });

  test(
      'Multi-currency shared group preserves FX snapshot and syncs subscribed personal share in group currency',
      () async {
    final cloud = _InMemoryShareApiClient();
    final host = await _buildNode(cloud);
    final friend = await _buildNode(cloud);
    addTearDown(() async {
      await host.db.close();
      await friend.db.close();
    });

    await host.fx.upsertExchangeRate(
      fromCurrency: 'JPY',
      toCurrency: 'HKD',
      rate: Decimal.parse('0.052000'),
      asOfDate: DateTime(2026, 12, 10),
      source: 'manual',
    );
    final group = await host.groups.createGroup(
      name: '北海道滑雪',
      selfName: 'Anson',
      memberNames: ['小明'],
      currency: 'HKD',
    );
    final hostId = group.members.firstWhere((m) => m.isSelf).id;
    final mingId = group.members.firstWhere((m) => m.name == '小明').id;

    await host.groups.createGroupExpense(
      group.id,
      payerMemberId: hostId,
      description: '溫泉拉麵',
      totalAmount: Decimal.parse('10000.00'),
      currency: 'JPY',
      splitMode: SplitMode.exact,
      roundingMode: RoundingMode.integer,
      splits: [
        SplitInput(memberId: hostId, exactAmount: Decimal.parse('4000.00')),
        SplitInput(memberId: mingId, exactAmount: Decimal.parse('6000.00')),
      ],
      occurredOn: DateTime(2026, 12, 10),
    );

    final shareLink = await host.shareSync.enableGroupShare(
      group.id,
      hostDisplayName: 'Anson',
      serverBaseUrl: 'https://share.test',
    );
    final sub = await friend.shareSync.subscribeToShareUrl(shareLink.shareUrl);
    final expSnap = sub.snapshot.expenses.single;
    expect(expSnap.currency, 'JPY');
    expect(formatMoneyString(expSnap.effectiveOriginalTotalAmount), '10000.00');
    expect(formatMoneyString(expSnap.effectiveGroupAmount), '520.00');
    expect(expSnap.splits.length, 2);
    expect(
      formatMoneyString(expSnap.splits[1].originalShareAmount!),
      '6000.00',
    );
    expect(formatMoneyString(expSnap.splits[1].shareAmount), '312.00');

    // Subscribed friend syncs personal share -> must record HKD 312.00 (group currency), not JPY 312.00!
    await friend.shareSync.updateSubscriptionSettings(
      sub.summary.id,
      claimedMemberId: mingId,
      autoSyncPersonalShare: true,
    );
    final friendTxs = await friend.txs.listTransactions();
    expect(friendTxs.length, 1);
    expect(friendTxs.single.currency, 'HKD');
    expect(formatMoneyString(friendTxs.single.amount), '312.00');
    expect(formatMoneyString(friendTxs.single.baseAmount), '312.00');
  });
}
