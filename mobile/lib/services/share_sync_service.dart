import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../data/share_api/share_api_client.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';
import '../domain/fx.dart';
import '../domain/money.dart';
import '../domain/settlements.dart';
import '../domain/shared_group.dart';
import 'fx_service.dart';
import 'groups_service.dart';
import 'settlements_service.dart';

const String defaultShareServerBaseUrl =
    'https://pocketledger-share.anson7875.workers.dev';

class GroupShareLinkView {
  const GroupShareLinkView({
    required this.groupId,
    required this.serverBaseUrl,
    required this.shareId,
    required this.encryptionKey,
    required this.shareUrl,
    required this.hostDisplayName,
    required this.expiresAt,
    required this.lastSyncedAt,
    required this.pendingSync,
    required this.lastError,
  });

  final int groupId;
  final String serverBaseUrl;
  final String shareId;
  final String encryptionKey;
  final String shareUrl;
  final String hostDisplayName;
  final DateTime? expiresAt;
  final DateTime? lastSyncedAt;
  final bool pendingSync;
  final String lastError;
}

class SubscribedSharedGroupSummary {
  const SubscribedSharedGroupSummary({
    required this.id,
    required this.serverBaseUrl,
    required this.shareId,
    required this.shareUrl,
    required this.groupName,
    required this.currency,
    required this.claimedMemberId,
    required this.claimedMemberName,
    required this.autoSyncPersonalShare,
    required this.personalAccountId,
    required this.personalCategoryId,
    required this.remoteVersion,
    required this.remoteUpdatedAt,
    required this.lastFetchedAt,
    required this.memberCount,
    required this.expenseCount,
    required this.totalSpent,
  });

  final int id;
  final String serverBaseUrl;
  final String shareId;
  final String shareUrl;
  final String groupName;
  final String currency;
  final int? claimedMemberId;
  final String claimedMemberName;
  final bool autoSyncPersonalShare;
  final int? personalAccountId;
  final int? personalCategoryId;
  final int remoteVersion;
  final DateTime? remoteUpdatedAt;
  final DateTime? lastFetchedAt;
  final int memberCount;
  final int expenseCount;
  final Decimal totalSpent;
}

class SubscribedSharedGroupDetail {
  const SubscribedSharedGroupDetail({
    required this.summary,
    required this.snapshot,
    required this.balances,
    required this.suggestedTransfers,
    required this.summaryText,
  });

  final SubscribedSharedGroupSummary summary;
  final SharedGroupSnapshot snapshot;
  final List<MemberBalance> balances;
  final List<SuggestedTransfer> suggestedTransfers;
  final String summaryText;
}

class ShareSyncService {
  ShareSyncService(
    this._db,
    this._api,
    this._groupsService,
    this._settlementsService,
    this._fxService,
  );

  static const String shareServerBaseUrlKey = 'share_server_base_url';

  final AppDatabase _db;
  final ShareApiClient _api;
  final GroupsService _groupsService;
  final SettlementsService _settlementsService;
  final FxService _fxService;

  Future<String> getShareServerBaseUrl() async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(shareServerBaseUrlKey)))
        .getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) {
      return defaultShareServerBaseUrl;
    }
    return row.value.trim();
  }

  Future<String> setShareServerBaseUrl(String rawUrl) async {
    final cleaned = SharedGroupCrypto.normalizeServerBaseUrl(rawUrl);
    await _db.into(_db.appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: shareServerBaseUrlKey,
            value: cleaned,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    return cleaned;
  }

  Future<String> resetShareServerBaseUrl() async {
    await (_db.delete(_db.appSettings)
          ..where((t) => t.key.equals(shareServerBaseUrlKey)))
        .go();
    return defaultShareServerBaseUrl;
  }

  Future<bool> testServerHealth([String? overrideUrl]) async {
    final target = overrideUrl != null
        ? SharedGroupCrypto.normalizeServerBaseUrl(overrideUrl)
        : await getShareServerBaseUrl();
    return _api.checkHealth(target);
  }

  Future<GroupShareLinkView?> getGroupShareLink(int groupId) async {
    final row = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      return null;
    }
    return _toShareLinkView(row);
  }

  Future<Map<int, GroupShareLinkView>> listAllGroupShareLinks() async {
    final rows = await _db.select(_db.groupShareLinks).get();
    return {for (final r in rows) r.groupId: _toShareLinkView(r)};
  }

  GroupShareLinkView _toShareLinkView(GroupShareLink row) {
    return GroupShareLinkView(
      groupId: row.groupId,
      serverBaseUrl: row.serverBaseUrl,
      shareId: row.shareId,
      encryptionKey: row.encryptionKey,
      shareUrl: SharedGroupCrypto.buildShareUrl(
        serverBaseUrl: row.serverBaseUrl,
        shareId: row.shareId,
        encryptionKey: row.encryptionKey,
      ),
      hostDisplayName: row.hostDisplayName,
      expiresAt: row.expiresAt,
      lastSyncedAt: row.lastSyncedAt,
      pendingSync: row.pendingSync,
      lastError: row.lastError,
    );
  }

  Future<SharedGroupSnapshot> _buildGroupSnapshot(
    int groupId, {
    required String hostDisplayName,
  }) async {
    final detail = await _groupsService.getGroup(groupId);
    final settlementsOverview =
        await _settlementsService.getGroupSettlements(groupId);

    final cleanedHost = hostDisplayName.trim();
    final members = [
      for (final m in detail.members)
        SharedMemberSnapshot(
          id: m.id,
          name: m.isSelf
              ? (cleanedHost.isNotEmpty
                  ? cleanedHost
                  : (m.name == '我' ? '群主' : m.name))
              : m.name,
          isHost: m.isSelf,
        ),
    ];

    final expenses = [
      for (final exp in detail.expenses)
        SharedExpenseSnapshot(
          syncUuid:
              exp.syncUuid.trim().isNotEmpty ? exp.syncUuid : 'exp-${exp.id}',
          payerMemberId: exp.payerMemberId,
          description: exp.description,
          totalAmount: exp.groupAmount,
          currency: exp.currency,
          fxRate: exp.fxRate,
          groupAmount: exp.groupAmount,
          originalTotalAmount: exp.totalAmount,
          splitMode: exp.splitMode,
          roundingMode: exp.roundingMode,
          occurredOn: exp.occurredOn,
          splits: [
            for (final sp in exp.splits)
              SharedSplitSnapshot(
                memberId: sp.memberId,
                shareAmount: sp.shareAmount,
                shareWeight: sp.shareWeight,
                originalShareAmount: sp.originalShareAmount,
              ),
          ],
        ),
    ];

    final settlements = [
      for (final st in settlementsOverview.records)
        SharedSettlementSnapshot(
          fromMemberId: st.fromMemberId,
          toMemberId: st.toMemberId,
          amount: st.amount,
          currency: st.currency,
          settledOn: st.settledOn,
          note: st.note,
        ),
    ];

    return SharedGroupSnapshot(
      snapshotVersion: 1,
      groupName: detail.name,
      currency: detail.currency,
      members: members,
      expenses: expenses,
      settlements: settlements,
    );
  }

  /// Enable E2EE read-only link sharing for a host group (creates a new share on the server).
  Future<GroupShareLinkView> enableGroupShare(
    int groupId, {
    String hostDisplayName = '',
    int? expiresInDays,
    String? serverBaseUrl,
  }) async {
    final existing = await getGroupShareLink(groupId);
    if (existing != null) {
      return syncGroupShare(
        groupId,
        hostDisplayName:
            hostDisplayName.trim().isNotEmpty ? hostDisplayName : null,
        expiresInDays: expiresInDays,
        updateExpiry: expiresInDays != null,
      );
    }

    final resolvedBaseUrl = serverBaseUrl != null
        ? SharedGroupCrypto.normalizeServerBaseUrl(serverBaseUrl)
        : await getShareServerBaseUrl();
    final key = SharedGroupCrypto.generateEncryptionKey();
    final snapshot = await _buildGroupSnapshot(
      groupId,
      hostDisplayName: hostDisplayName,
    );
    final cipher = await SharedGroupCrypto.encryptJson(
      keyBase64Url: key,
      payload: snapshot.toJson(),
    );

    final created = await _api.createShare(
      serverBaseUrl: resolvedBaseUrl,
      ciphertext: cipher.ciphertextBase64Url,
      iv: cipher.ivBase64Url,
      expiresInDays: expiresInDays,
    );

    final nowUtc = DateTime.now().toUtc();
    await _db.into(_db.groupShareLinks).insertOnConflictUpdate(
          GroupShareLinksCompanion.insert(
            groupId: drift.Value(groupId),
            serverBaseUrl: resolvedBaseUrl,
            shareId: created.shareId,
            editToken: created.editToken,
            encryptionKey: key,
            hostDisplayName: drift.Value(hostDisplayName.trim()),
            expiresAt: drift.Value(created.expiresAt),
            lastSyncedAt: drift.Value(created.updatedAt),
            pendingSync: const drift.Value(false),
            lastError: const drift.Value(''),
            updatedAt: drift.Value(nowUtc),
          ),
        );

    return (await getGroupShareLink(groupId))!;
  }

  /// Encrypt and push latest local group state to the host's active cloud share link.
  Future<GroupShareLinkView> syncGroupShare(
    int groupId, {
    String? hostDisplayName,
    int? expiresInDays,
    bool updateExpiry = false,
  }) async {
    final linkRow = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (linkRow == null) {
      throw const NotFoundError('此群組尚未開啟唯讀分享連結。');
    }

    final effectiveHostName = (hostDisplayName ?? linkRow.hostDisplayName).trim();
    final snapshot = await _buildGroupSnapshot(
      groupId,
      hostDisplayName: effectiveHostName,
    );
    final cipher = await SharedGroupCrypto.encryptJson(
      keyBase64Url: linkRow.encryptionKey,
      payload: snapshot.toJson(),
    );

    final updated = await _api.updateShare(
      serverBaseUrl: linkRow.serverBaseUrl,
      shareId: linkRow.shareId,
      editToken: linkRow.editToken,
      ciphertext: cipher.ciphertextBase64Url,
      iv: cipher.ivBase64Url,
      expiresInDays: expiresInDays,
      updateExpiry: updateExpiry,
    );

    final nowUtc = DateTime.now().toUtc();
    await (_db.update(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .write(
      GroupShareLinksCompanion(
        hostDisplayName: drift.Value(effectiveHostName),
        expiresAt: drift.Value(updated.expiresAt),
        lastSyncedAt: drift.Value(updated.updatedAt),
        pendingSync: const drift.Value(false),
        lastError: const drift.Value(''),
        updatedAt: drift.Value(nowUtc),
      ),
    );

    return (await getGroupShareLink(groupId))!;
  }

  /// Best-effort silent background sync after local group edits; marks pendingSync if offline.
  Future<void> markGroupSharePendingAndSync(int groupId) async {
    final linkRow = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (linkRow == null) {
      return;
    }

    await (_db.update(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .write(
      GroupShareLinksCompanion(
        pendingSync: const drift.Value(true),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );

    try {
      await syncGroupShare(groupId);
    } on DomainError catch (exc) {
      await (_db.update(_db.groupShareLinks)
            ..where((t) => t.groupId.equals(groupId)))
          .write(
        GroupShareLinksCompanion(
          pendingSync: const drift.Value(true),
          lastError: drift.Value(_truncateError(exc.message)),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );
    } on Object catch (exc) {
      await (_db.update(_db.groupShareLinks)
            ..where((t) => t.groupId.equals(groupId)))
          .write(
        GroupShareLinksCompanion(
          pendingSync: const drift.Value(true),
          lastError: drift.Value(_truncateError(exc.toString())),
          updatedAt: drift.Value(DateTime.now().toUtc()),
        ),
      );
    }
  }

  /// Retry pushing any host-shared groups that accumulated changes while offline.
  Future<int> syncAllPendingHostShares() async {
    final pendingRows = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.pendingSync.equals(true)))
        .get();
    var synced = 0;
    for (final row in pendingRows) {
      try {
        await syncGroupShare(row.groupId);
        synced += 1;
      } on Object catch (exc) {
        await (_db.update(_db.groupShareLinks)
              ..where((t) => t.groupId.equals(row.groupId)))
            .write(
          GroupShareLinksCompanion(
            pendingSync: const drift.Value(true),
            lastError: drift.Value(_truncateError(exc.toString())),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
      }
    }
    return synced;
  }

  /// Delete the current cloud link (best effort) and mint a brand new shareId + key.
  Future<GroupShareLinkView> regenerateGroupShare(
    int groupId, {
    String? hostDisplayName,
    int? expiresInDays,
  }) async {
    final oldRow = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .getSingleOrNull();
    final effectiveHostName = (hostDisplayName ?? oldRow?.hostDisplayName ?? '').trim();
    final baseUrl = oldRow?.serverBaseUrl ?? await getShareServerBaseUrl();

    if (oldRow != null) {
      try {
        await _api.deleteShare(
          serverBaseUrl: oldRow.serverBaseUrl,
          shareId: oldRow.shareId,
          editToken: oldRow.editToken,
        );
      } on Object {
        // Best-effort cleanup of the previous link.
      }
      await (_db.delete(_db.groupShareLinks)
            ..where((t) => t.groupId.equals(groupId)))
          .go();
    }

    return enableGroupShare(
      groupId,
      hostDisplayName: effectiveHostName,
      expiresInDays: expiresInDays,
      serverBaseUrl: baseUrl,
    );
  }

  /// Revoke and delete cloud ciphertext + local host link metadata.
  Future<void> revokeGroupShare(int groupId) async {
    final row = await (_db.select(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .getSingleOrNull();
    if (row == null) {
      return;
    }
    await _api.deleteShare(
      serverBaseUrl: row.serverBaseUrl,
      shareId: row.shareId,
      editToken: row.editToken,
    );
    await (_db.delete(_db.groupShareLinks)
          ..where((t) => t.groupId.equals(groupId)))
        .go();
  }

  // ==================== Friend Read-Only Subscriptions ====================

  Future<List<SubscribedSharedGroupSummary>> listSubscriptions() async {
    final rows = await (_db.select(_db.subscribedSharedGroups)
          ..orderBy([(t) => drift.OrderingTerm.desc(t.updatedAt)]))
        .get();
    return [for (final r in rows) _toSubscriptionSummary(r)];
  }

  Future<SubscribedSharedGroupDetail> getSubscription(int subscriptionId) async {
    final row = await (_db.select(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到已訂閱的分帳群組（ID: $subscriptionId）。');
    }
    final snapshot = SharedGroupSnapshot.fromJson(
      jsonDecode(row.snapshotJson) as Map<String, dynamic>,
    );
    final summary = _toSubscriptionSummary(row, snapshot: snapshot);
    final balances = snapshot.computeBalances(
      claimedMemberId: row.claimedMemberId,
    );
    final transfers = snapshot.computePlan(
      claimedMemberId: row.claimedMemberId,
    );
    final summaryText = formatSettlementSummary(
      groupName: snapshot.groupName,
      currency: snapshot.currency,
      totalSpent: snapshot.totalSpent,
      plan: transfers,
    );
    return SubscribedSharedGroupDetail(
      summary: summary,
      snapshot: snapshot,
      balances: balances,
      suggestedTransfers: transfers,
      summaryText: summaryText,
    );
  }

  Future<SubscribedSharedGroupDetail> subscribeToShareUrl(String rawUrl) async {
    final parsed = SharedGroupCrypto.parseShareUrl(rawUrl);
    final fetched = await _api.getShare(
      serverBaseUrl: parsed.serverBaseUrl,
      shareId: parsed.shareId,
    );
    final decodedMap = await SharedGroupCrypto.decryptJson(
      keyBase64Url: parsed.encryptionKey,
      ciphertextBase64Url: fetched.ciphertext,
      ivBase64Url: fetched.iv,
    );
    final snapshot = SharedGroupSnapshot.fromJson(decodedMap);
    final canonicalJson = jsonEncode(snapshot.toJson());
    final nowUtc = DateTime.now().toUtc();

    final existing = await (_db.select(_db.subscribedSharedGroups)
          ..where(
            (t) =>
                t.serverBaseUrl.equals(parsed.serverBaseUrl) &
                t.shareId.equals(parsed.shareId),
          ))
        .getSingleOrNull();

    final int subscriptionId;
    if (existing == null) {
      final inserted =
          await _db.into(_db.subscribedSharedGroups).insertReturning(
                SubscribedSharedGroupsCompanion.insert(
                  serverBaseUrl: parsed.serverBaseUrl,
                  shareId: parsed.shareId,
                  encryptionKey: parsed.encryptionKey,
                  shareUrl: parsed.canonicalShareUrl,
                  groupName: snapshot.groupName,
                  currency: drift.Value(snapshot.currency),
                  snapshotJson: drift.Value(canonicalJson),
                  remoteVersion: drift.Value(fetched.version),
                  remoteUpdatedAt: drift.Value(fetched.updatedAt),
                  lastFetchedAt: drift.Value(nowUtc),
                ),
              );
      subscriptionId = inserted.id;
    } else {
      await (_db.update(_db.subscribedSharedGroups)
            ..where((t) => t.id.equals(existing.id)))
          .write(
        SubscribedSharedGroupsCompanion(
          encryptionKey: drift.Value(parsed.encryptionKey),
          shareUrl: drift.Value(parsed.canonicalShareUrl),
          groupName: drift.Value(snapshot.groupName),
          currency: drift.Value(snapshot.currency),
          snapshotJson: drift.Value(canonicalJson),
          remoteVersion: drift.Value(fetched.version),
          remoteUpdatedAt: drift.Value(fetched.updatedAt),
          lastFetchedAt: drift.Value(nowUtc),
          updatedAt: drift.Value(nowUtc),
        ),
      );
      subscriptionId = existing.id;
      await _reconcileSubscribedPersonalShares(subscriptionId);
    }

    return getSubscription(subscriptionId);
  }

  Future<SubscribedSharedGroupDetail> refreshSubscription(
    int subscriptionId,
  ) async {
    final row = await (_db.select(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .getSingleOrNull();
    if (row == null) {
      throw const NotFoundError('找不到已訂閱的分帳群組。');
    }

    final fetched = await _api.getShare(
      serverBaseUrl: row.serverBaseUrl,
      shareId: row.shareId,
    );
    final decodedMap = await SharedGroupCrypto.decryptJson(
      keyBase64Url: row.encryptionKey,
      ciphertextBase64Url: fetched.ciphertext,
      ivBase64Url: fetched.iv,
    );
    final snapshot = SharedGroupSnapshot.fromJson(decodedMap);
    final canonicalJson = jsonEncode(snapshot.toJson());
    final nowUtc = DateTime.now().toUtc();

    var nextClaimedId = row.claimedMemberId;
    var nextClaimedName = row.claimedMemberName;
    if (nextClaimedId != null) {
      final matched = snapshot.members
          .where((m) => m.id == nextClaimedId)
          .firstOrNull;
      if (matched == null) {
        nextClaimedId = null;
        nextClaimedName = '';
      } else {
        nextClaimedName = matched.name;
      }
    }

    await (_db.update(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .write(
      SubscribedSharedGroupsCompanion(
        groupName: drift.Value(snapshot.groupName),
        currency: drift.Value(snapshot.currency),
        claimedMemberId: drift.Value(nextClaimedId),
        claimedMemberName: drift.Value(nextClaimedName),
        snapshotJson: drift.Value(canonicalJson),
        remoteVersion: drift.Value(fetched.version),
        remoteUpdatedAt: drift.Value(fetched.updatedAt),
        lastFetchedAt: drift.Value(nowUtc),
        updatedAt: drift.Value(nowUtc),
      ),
    );

    await _reconcileSubscribedPersonalShares(subscriptionId);
    return getSubscription(subscriptionId);
  }

  Future<int> refreshAllSubscriptions() async {
    final rows = await _db.select(_db.subscribedSharedGroups).get();
    var count = 0;
    for (final row in rows) {
      try {
        await refreshSubscription(row.id);
        count += 1;
      } on Object {
        // Best-effort refresh; keep cached snapshot intact when offline or expired.
      }
    }
    return count;
  }

  Future<SubscribedSharedGroupDetail> updateSubscriptionSettings(
    int subscriptionId, {
    int? claimedMemberId,
    bool clearClaimedMember = false,
    bool? autoSyncPersonalShare,
    int? personalAccountId,
    int? personalCategoryId,
    String baseCurrency = 'HKD',
  }) async {
    final row = await (_db.select(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .getSingleOrNull();
    if (row == null) {
      throw const NotFoundError('找不到已訂閱的分帳群組。');
    }
    final snapshot = SharedGroupSnapshot.fromJson(
      jsonDecode(row.snapshotJson) as Map<String, dynamic>,
    );

    var targetClaimedId = clearClaimedMember ? null : (claimedMemberId ?? row.claimedMemberId);
    var targetClaimedName = '';
    if (targetClaimedId != null) {
      final member = snapshot.members
          .where((m) => m.id == targetClaimedId)
          .firstOrNull;
      if (member == null) {
        throw const NotFoundError('在該群組快照中找不到選擇的成員。');
      }
      targetClaimedName = member.name;
    }

    await (_db.update(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .write(
      SubscribedSharedGroupsCompanion(
        claimedMemberId: drift.Value(targetClaimedId),
        claimedMemberName: drift.Value(targetClaimedName),
        autoSyncPersonalShare: drift.Value(
          autoSyncPersonalShare ?? row.autoSyncPersonalShare,
        ),
        personalAccountId: drift.Value(
          personalAccountId ?? row.personalAccountId,
        ),
        personalCategoryId: drift.Value(
          personalCategoryId ?? row.personalCategoryId,
        ),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );

    await _reconcileSubscribedPersonalShares(
      subscriptionId,
      baseCurrency: baseCurrency,
    );
    return getSubscription(subscriptionId);
  }

  Future<void> unsubscribe(
    int subscriptionId, {
    bool deleteSyncedTransactions = false,
  }) async {
    final row = await (_db.select(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .getSingleOrNull();
    if (row == null) {
      return;
    }
    await _db.transaction(() async {
      if (deleteSyncedTransactions) {
        await (_db.delete(_db.transactions)
              ..where(
                (t) => t.sourceSharedExpenseKey.like('${row.shareId}:%'),
              ))
            .go();
      }
      await (_db.delete(_db.subscribedSharedGroups)
            ..where((t) => t.id.equals(subscriptionId)))
          .go();
    });
  }

  /// Idempotently reconcile ADR-0001 `[分帳]` local Transactions for a subscribed group.
  Future<void> _reconcileSubscribedPersonalShares(
    int subscriptionId, {
    String baseCurrency = 'HKD',
  }) async {
    final row = await (_db.select(_db.subscribedSharedGroups)
          ..where((t) => t.id.equals(subscriptionId)))
        .getSingleOrNull();
    if (row == null ||
        !row.autoSyncPersonalShare ||
        row.claimedMemberId == null) {
      return;
    }

    final snapshot = SharedGroupSnapshot.fromJson(
      jsonDecode(row.snapshotJson) as Map<String, dynamic>,
    );
    final memberId = row.claimedMemberId!;
    final account = await _resolveAccount(row.personalAccountId);
    final category = await _resolveExpenseCategory(row.personalCategoryId);
    final normBase = normalizeCurrency(baseCurrency);

    final desired = <String, ({SharedExpenseSnapshot exp, Decimal share})>{};
    for (final exp in snapshot.expenses) {
      final split =
          exp.splits.where((s) => s.memberId == memberId).firstOrNull;
      if (split != null && split.shareAmount > zeroMoney) {
        final key = '${row.shareId}:${exp.syncUuid}';
        desired[key] = (exp: exp, share: quantizeMoney(split.shareAmount));
      }
    }

    // Resolve FX rates asynchronously outside DB write transaction where needed.
    // All split.shareAmount values are denominated in snapshot.currency.
    final groupCur = normalizeCurrency(snapshot.currency);
    final resolvedFx = <String, ({Decimal rate, Decimal baseAmount})>{};
    for (final entry in desired.entries) {
      if (groupCur == normBase) {
        resolvedFx[entry.key] = (rate: oneRate, baseAmount: entry.value.share);
      } else {
        final rate = await _fxService.resolveRate(
          fromCurrency: groupCur,
          toCurrency: normBase,
          asOfDate: entry.value.exp.occurredOn,
        );
        resolvedFx[entry.key] = (
          rate: rate,
          baseAmount: convertAmount(entry.value.share, rate),
        );
      }
    }

    await _db.transaction(() async {
      final existingRows = await (_db.select(_db.transactions)
            ..where((t) => t.sourceSharedExpenseKey.like('${row.shareId}:%')))
          .get();
      final existingByKey = <String, Transaction>{
        for (final tx in existingRows)
          if (tx.sourceSharedExpenseKey != null) tx.sourceSharedExpenseKey!: tx,
      };

      for (final existing in existingRows) {
        final k = existing.sourceSharedExpenseKey;
        if (k == null || !desired.containsKey(k)) {
          await (_db.delete(_db.transactions)
                ..where((t) => t.id.equals(existing.id)))
              .go();
        }
      }

      final nowUtc = DateTime.now().toUtc();
      for (final entry in desired.entries) {
        final k = entry.key;
        final exp = entry.value.exp;
        final share = entry.value.share;
        final fx = resolvedFx[k]!;
        final rawNote = '[分帳] ${snapshot.groupName} - ${exp.description}';
        final note = rawNote.length > 200 ? rawNote.substring(0, 200) : rawNote;

        final existing = existingByKey[k];
        if (existing == null) {
          await _db.into(_db.transactions).insert(
                TransactionsCompanion.insert(
                  transactionType: TransactionType.expense.value,
                  accountId: account.id,
                  toAccountId: const drift.Value(null),
                  categoryId: drift.Value(category.id),
                  amount: share,
                  currency: drift.Value(groupCur),
                  fxRate: drift.Value(fx.rate),
                  baseAmount: drift.Value(fx.baseAmount),
                  occurredOn: exp.occurredOn,
                  note: drift.Value(note),
                  sourceSharedExpenseKey: drift.Value(k),
                ),
              );
        } else {
          await (_db.update(_db.transactions)
                ..where((t) => t.id.equals(existing.id)))
              .write(
            TransactionsCompanion(
              accountId: drift.Value(account.id),
              categoryId: drift.Value(category.id),
              amount: drift.Value(share),
              currency: drift.Value(groupCur),
              fxRate: drift.Value(fx.rate),
              baseAmount: drift.Value(fx.baseAmount),
              occurredOn: drift.Value(exp.occurredOn),
              note: drift.Value(note),
              updatedAt: drift.Value(nowUtc),
            ),
          );
        }
      }
    });
  }

  Future<Account> _resolveAccount(int? accountId) async {
    if (accountId != null) {
      final match = await (_db.select(_db.accounts)
            ..where((t) => t.id.equals(accountId) & t.isArchived.equals(false)))
          .getSingleOrNull();
      if (match != null) {
        return match;
      }
    }
    final rows = await (_db.select(_db.accounts)
          ..where((t) => t.isArchived.equals(false))
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.isDefault),
            (t) => drift.OrderingTerm.asc(t.id),
          ]))
        .get();
    if (rows.isEmpty) {
      throw const NotFoundError('請先建立至少一個未封存帳戶。');
    }
    return rows.first;
  }

  Future<Category> _resolveExpenseCategory(int? categoryId) async {
    if (categoryId != null) {
      final match = await (_db.select(_db.categories)
            ..where(
              (t) =>
                  t.id.equals(categoryId) &
                  t.categoryType.equals(CategoryType.expense.value) &
                  t.isArchived.equals(false),
            ))
          .getSingleOrNull();
      if (match != null) {
        return match;
      }
    }
    final rows = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(CategoryType.expense.value) &
                t.isArchived.equals(false),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    if (rows.isEmpty) {
      throw const NotFoundError('找不到可用的支出分類。');
    }
    return rows.firstWhere(
      (c) => c.name == '餐飲',
      orElse: () => rows.first,
    );
  }

  SubscribedSharedGroupSummary _toSubscriptionSummary(
    SubscribedSharedGroup row, {
    SharedGroupSnapshot? snapshot,
  }) {
    final parsed = snapshot ??
        SharedGroupSnapshot.fromJson(
          jsonDecode(row.snapshotJson) as Map<String, dynamic>,
        );
    return SubscribedSharedGroupSummary(
      id: row.id,
      serverBaseUrl: row.serverBaseUrl,
      shareId: row.shareId,
      shareUrl: row.shareUrl,
      groupName: row.groupName,
      currency: row.currency,
      claimedMemberId: row.claimedMemberId,
      claimedMemberName: row.claimedMemberName,
      autoSyncPersonalShare: row.autoSyncPersonalShare,
      personalAccountId: row.personalAccountId,
      personalCategoryId: row.personalCategoryId,
      remoteVersion: row.remoteVersion,
      remoteUpdatedAt: row.remoteUpdatedAt,
      lastFetchedAt: row.lastFetchedAt,
      memberCount: parsed.members.length,
      expenseCount: parsed.expenses.length,
      totalSpent: parsed.totalSpent,
    );
  }

  String _truncateError(String msg) {
    final trimmed = msg.trim();
    return trimmed.length > 250 ? trimmed.substring(0, 250) : trimmed;
  }
}
