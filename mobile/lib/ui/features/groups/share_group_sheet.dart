import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/errors.dart';
import '../../../providers/app_providers.dart';
import '../../../services/groups_service.dart';
import '../../../services/share_sync_service.dart';
import '../../theme/bento_theme.dart';
import '../../widgets/bento_shared.dart';
import '../../widgets/qr_code_view.dart';

Future<void> showShareGroupSheet(
  BuildContext context,
  SplitGroupDetail detail,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ShareGroupSheet(detail: detail),
  );
}

class _ShareGroupSheet extends ConsumerStatefulWidget {
  const _ShareGroupSheet({required this.detail});

  final SplitGroupDetail detail;

  @override
  ConsumerState<_ShareGroupSheet> createState() => _ShareGroupSheetState();
}

class _ShareGroupSheetState extends ConsumerState<_ShareGroupSheet> {
  final TextEditingController _hostNameController = TextEditingController();
  int? _expiresInDays = 30;
  bool _busy = false;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    final selfMember = widget.detail.members.where((m) => m.isSelf).firstOrNull;
    if (selfMember != null && selfMember.name != '我') {
      _hostNameController.text = selfMember.name;
    }
  }

  @override
  void dispose() {
    _hostNameController.dispose();
    super.dispose();
  }

  void _syncInitialFromLink(GroupShareLinkView? link) {
    if (_initialized || link == null) {
      return;
    }
    _initialized = true;
    if (link.hostDisplayName.isNotEmpty) {
      _hostNameController.text = link.hostDisplayName;
    }
  }

  Future<void> _enableOrSync(GroupShareLinkView? existing) async {
    if (_busy) {
      return;
    }
    final selfMember = widget.detail.members.where((m) => m.isSelf).firstOrNull;
    final hostName = _hostNameController.text.trim();
    if (existing == null && (selfMember?.name == '我') && hostName.isEmpty) {
      showAppSnackBar(
        context,
        '請輸入你對外顯示的名稱（例如 Anson），避免朋友看到「我」造成混淆。',
        isError: true,
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final svc = ref.read(shareSyncServiceProvider);
      if (existing == null) {
        await svc.enableGroupShare(
          widget.detail.id,
          hostDisplayName: hostName,
          expiresInDays: _expiresInDays,
        );
        if (mounted) {
          showAppSnackBar(context, '已產生端對端加密唯讀分享連結');
        }
      } else {
        await svc.syncGroupShare(
          widget.detail.id,
          hostDisplayName: hostName.isNotEmpty ? hostName : null,
          expiresInDays: _expiresInDays,
          updateExpiry: true,
        );
        if (mounted) {
          showAppSnackBar(context, '已將最新分帳加密同步到雲端連結');
        }
      }
      bumpLedgerRevision(ref);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _regenerateLink() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('重設分享連結？'),
        content: const Text(
          '系統會刪除舊連結並重新產生新的連結與加密金鑰，先前分享給朋友的舊連結將立即失效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('確認重設'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    setState(() => _busy = true);
    try {
      await ref.read(shareSyncServiceProvider).regenerateGroupShare(
            widget.detail.id,
            hostDisplayName: _hostNameController.text.trim(),
            expiresInDays: _expiresInDays,
          );
      bumpLedgerRevision(ref);
      if (mounted) {
        showAppSnackBar(context, '已重設唯讀分享連結（舊連結已作廢）');
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _revokeLink() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('停用唯讀分享？'),
        content: const Text('這會從雲端刪除加密後的群組快照，朋友將無法再開啟先前連結。你隨時可重新開啟分享。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('停用分享'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    setState(() => _busy = true);
    try {
      await ref.read(shareSyncServiceProvider).revokeGroupShare(widget.detail.id);
      bumpLedgerRevision(ref);
      if (mounted) {
        Navigator.of(context).pop();
        showAppSnackBar(context, '已停用並刪除雲端唯讀連結');
      }
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final linkAsync = ref.watch(groupShareLinkProvider(widget.detail.id));
    final colorScheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
      child: SingleChildScrollView(
        child: linkAsync.when(
          data: (link) {
            _syncInitialFromLink(link);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '端對端加密・唯讀分享連結',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  '手機本地會先以 AES-256-GCM 加密後才上傳，解密金鑰只留在網址 #k 片段，只有你能修改帳目，朋友點連結或掃 QR Code 僅能唯讀檢視。',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _hostNameController,
                  decoration: const InputDecoration(
                    labelText: '你的對外顯示名稱',
                    hintText: '例如：Anson（取代群組內的「我」）',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  key: ValueKey('share_exp_$_expiresInDays'),
                  initialValue: _expiresInDays,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '連結有效期限'),
                  items: const [
                    DropdownMenuItem<int?>(
                      value: 30,
                      child: Text(
                        '30 天後自動過期（推薦）',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem<int?>(
                      value: 90,
                      child: Text(
                        '90 天後自動過期',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text(
                        '永久有效（直到手動停用）',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _expiresInDays = v),
                ),
                const SizedBox(height: 14),
                if (link != null) ...[
                  Center(child: QrCodeView(data: link.shareUrl, size: 170)),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              link.pendingSync
                                  ? Icons.cloud_upload_outlined
                                  : Icons.verified_user_outlined,
                              size: 16,
                              color: link.pendingSync
                                  ? const Color(0xFFD97706)
                                  : BentoColors.incomeColor(brightness),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                link.pendingSync
                                    ? '待同步更新（將於連線時自動推送）'
                                    : '已與雲端加密連結同步',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (link.lastError.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            link.lastError,
                            style: TextStyle(
                              fontSize: 11,
                              color: BentoColors.expenseColor(brightness),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        SelectableText(
                          link.shareUrl,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: link.shareUrl),
                            );
                            if (context.mounted) {
                              showAppSnackBar(context, '已複製唯讀分享連結');
                            }
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('複製連結'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () async {
                            try {
                              await ref
                                  .read(localPlatformActionsProvider)
                                  .shareText(
                                    text:
                                        '【${widget.detail.name}】唯讀分帳連結：\n${link.shareUrl}',
                                    subject: '【${widget.detail.name}】分帳明細',
                                  );
                            } on DomainError catch (exc) {
                              if (context.mounted) {
                                showAppSnackBar(
                                  context,
                                  exc.message,
                                  isError: true,
                                );
                              }
                            }
                          },
                          icon: const Icon(Icons.share_outlined, size: 16),
                          label: const Text('傳給朋友'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _enableOrSync(link),
                        icon: const Icon(Icons.sync_rounded, size: 16),
                        label: Text(_busy ? '同步中...' : '立即同步'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _regenerateLink,
                        icon: const Icon(Icons.vpn_key_outlined, size: 16),
                        label: const Text('重設新連結'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : _revokeLink,
                        icon: Icon(
                          Icons.link_off_rounded,
                          size: 16,
                          color: BentoColors.expenseColor(brightness),
                        ),
                        label: Text(
                          '停用分享',
                          style: TextStyle(
                            color: BentoColors.expenseColor(brightness),
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _enableOrSync(null),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.enhanced_encryption_outlined),
                    label: Text(_busy ? '加密建立中...' : '建立唯讀加密分享連結'),
                  ),
                ],
              ],
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (err, _) => Padding(
            padding: const EdgeInsets.all(16),
            child: Text('載入分享狀態失敗：$err'),
          ),
        ),
      ),
    );
  }
}
