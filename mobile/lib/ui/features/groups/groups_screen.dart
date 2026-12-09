import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/errors.dart';
import '../../../domain/fx.dart';
import '../../../domain/money.dart';
import '../../../providers/app_providers.dart';
import '../../../services/groups_service.dart';
import '../../widgets/bento_shared.dart';
import 'group_detail_screen.dart';

class GroupsScreen extends ConsumerWidget {
  const GroupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupsAsync = ref.watch(groupsProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          await triggerFxRefresh(ref, force: false);
          bumpLedgerRevision(ref);
          await ref.read(groupsProvider.future);
        },
        child: groupsAsync.when(
          data: (groups) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                if (groups.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '尚無分帳群組',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '建立旅遊、聚餐或合租群組，支援均分／指定金額／份數分攤與最少轉帳結算，也可直接從手機聯絡人挑選朋友姓名。',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () =>
                                _showCreateGroupDialog(context, ref),
                            icon: const Icon(Icons.group_add_outlined, size: 18),
                            label: const Text('建立第一個分帳群組'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  for (final group in groups) ...[
                    _GroupSummaryCard(
                      group: group,
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => GroupDetailScreen(groupId: group.id),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('載入分帳群組失敗：$err'),
                ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_add_group',
        onPressed: () => _showCreateGroupDialog(context, ref),
        icon: const Icon(Icons.group_add_outlined),
        label: const Text('新增群組'),
      ),
    );
  }
}

class _GroupSummaryCard extends StatelessWidget {
  const _GroupSummaryCard({
    required this.group,
    required this.onTap,
  });

  final SplitGroupSummary group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      group.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      group.currency,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      '${group.memberCount} 位成員 · ${group.expenseCount} 筆消費',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      formatMoney(group.totalSpent, currency: group.currency),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showCreateGroupDialog(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _CreateGroupSheet(),
  );
}

class _CreateGroupSheet extends ConsumerStatefulWidget {
  const _CreateGroupSheet();

  @override
  ConsumerState<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends ConsumerState<_CreateGroupSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _selfController =
      TextEditingController(text: '我');
  final TextEditingController _friendInputController = TextEditingController();
  final List<String> _friends = [];
  late String _currency;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _currency = ref.read(defaultCurrencyProvider);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _selfController.dispose();
    _friendInputController.dispose();
    super.dispose();
  }

  void _addFriendName(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) {
      return;
    }
    if (cleaned == _selfController.text.trim() || _friends.contains(cleaned)) {
      showAppSnackBar(context, '成員「$cleaned」已在名單中。', isError: true);
      return;
    }
    setState(() {
      _friends.add(cleaned);
      _friendInputController.clear();
    });
  }

  Future<void> _pickContact() async {
    try {
      final name =
          await ref.read(localPlatformActionsProvider).pickContactName();
      if (!mounted || name == null) {
        return;
      }
      _addFriendName(name);
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    }
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    setState(() => _submitting = true);
    try {
      final created = await ref.read(groupsServiceProvider).createGroup(
            name: _nameController.text,
            selfName: _selfController.text,
            memberNames: _friends,
            currency: _currency,
          );
      bumpLedgerRevision(ref);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GroupDetailScreen(groupId: created.id),
        ),
      );
    } on DomainError catch (exc) {
      if (mounted) {
        showAppSnackBar(context, exc.message, isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '建立分帳群組',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: '群組名稱',
                hintText: '例如：東京五日遊、西貢聚餐',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _selfController,
                    decoration: const InputDecoration(labelText: '我的稱呼'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('grp_cur_$_currency'),
                    initialValue: _currency,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '群組幣別'),
                    items: [
                      for (final (code, _) in supportedCurrencies)
                        DropdownMenuItem(
                          value: code,
                          child: Text(
                            code,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _currency = val);
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '分帳朋友',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed: _pickContact,
                  icon: const Icon(Icons.contacts_outlined, size: 16),
                  label: const Text('從聯絡人挑選'),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _friendInputController,
                    decoration: const InputDecoration(
                      labelText: '輸入成員姓名',
                      hintText: '例如：小明',
                    ),
                    onSubmitted: _addFriendName,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () => _addFriendName(_friendInputController.text),
                  child: const Text('加入'),
                ),
              ],
            ),
            if (_friends.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final friend in _friends)
                    InputChip(
                      label: Text(friend),
                      onDeleted: () {
                        setState(() => _friends.remove(friend));
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _submitting ? null : _submit,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(_submitting ? '建立中...' : '建立群組'),
            ),
          ],
        ),
      ),
    );
  }
}
