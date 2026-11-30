import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/providers.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../data/models/snapshot_model.dart';
import '../providers/snapshot_providers.dart';

/// 本地快照页（指令 22 四②）。
///
/// 【为什么快照比「云端备份」更常被用到】云端备份是给「手机丢了」准备的，
/// 一年用不上一次；快照是给「我刚才手抖了」准备的，一周可能用三次。
/// 所以它必须是一个能立刻点到的地方，而不是埋在设置页第三层。
///
/// 【回滚会再存一份】回滚前自动 create(before_rollback) —— 否则用户
/// 回滚到错的快照，就再也回不到刚才的状态了，这是最典型的「救命功能反噬」。
class SnapshotScreen extends ConsumerWidget {
  const SnapshotScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const SnapshotScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<SnapshotModel>> async =
        ref.watch(snapshotListProvider);

    return Scaffold(
      appBar: LedgerAppBar(
        title: '本地快照',
        subtitle: '打包全部账目存本地，不经过网络',
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('snapshot-create'),
            tooltip: '立即存档',
            onPressed: () => _create(context, ref),
            icon: const Icon(Icons.add_a_photo_outlined),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('snapshot-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          key: const ValueKey<String>('snapshot-error'),
          child: Text('快照读取失败：' + error.toString()),
        ),
        data: (List<SnapshotModel> snapshots) {
          if (snapshots.isEmpty) {
            return EmptyStateWidget(
              key: const ValueKey<String>('snapshot-empty'),
              icon: Icons.history_rounded,
              title: '还没有快照',
              hint: '存档会把当前全部账目打包进本地，最多保留 ' +
                  SnapshotListNotifierLimitText.value +
                  ' 份，旧的自动清掉。',
              actionLabel: '存一份',
              onAction: () => _create(context, ref),
            );
          }
          return ListView(
            key: const ValueKey<String>('snapshot-body'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
                child: Text(
                  '共 ' + snapshots.length.toString() + ' 份 · 只存在这台设备上',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
              // 快照是「一本存档簿」，逐份落下来比整屏一起出现更像在翻。
              ...snapshots.indexed.map(
                ((int, SnapshotModel) entry) => EntryFade(
                  index: entry.$1 + 1,
                  child: _SnapshotCard(snapshot: entry.$2),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(snapshotListProvider.notifier).createSnapshot();
      if (!context.mounted) return;
      AppToast.success(context, '已存档');
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '存档失败：' + error.toString());
    }
  }
}

/// 保留上限的展示文案。数字本身在 DAO 里（[SnapshotDao.maxSnapshots]），
/// 这里只负责把它写成人话，避免两处各写一个 12。
class SnapshotListNotifierLimitText {
  const SnapshotListNotifierLimitText._();

  static const String value = '12';
}

class _SnapshotCard extends ConsumerWidget {
  const _SnapshotCard({required this.snapshot});

  final SnapshotModel snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    return Container(
      key: ValueKey<String>('snapshot-card-' + snapshot.id),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
      // 卡片：底是 surface、边只有浅色有（深色靠色阶分层）。
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(scheme.brightness),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(scheme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  snapshot.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typography.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (snapshot.isAutomatic)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                  child: Text(
                    '自动',
                    style: typography.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            snapshotReasonLabel(snapshot.reason) +
                ' · ' +
                snapshot.recordCount.toString() +
                ' 条 · ' +
                snapshot.sizeText,
            key: ValueKey<String>('snapshot-meta-' + snapshot.id),
            style: typography.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              TextButton.icon(
                key: ValueKey<String>('snapshot-restore-' + snapshot.id),
                onPressed: () => _restore(context, ref),
                icon:
                    const Icon(Icons.settings_backup_restore_rounded, size: 18),
                label: const Text('回滚到这份'),
              ),
              IconButton(
                key: ValueKey<String>('snapshot-delete-' + snapshot.id),
                tooltip: '删除',
                onPressed: () => _delete(context, ref),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: AppTheme.iconSm,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    // V5 三②：先把「现在有多少笔」查出来。
    // 弹窗原来只说「会被替换成快照里的状态」，可用户真正要判断的是
    // 「我会丢多少」—— 一份三天前的快照，中间记了 40 笔，这两句
    // 数字摆在一起他才知道自己在做什么。
    final int currentCount = await ref.read(transactionDaoProvider).count();
    if (!context.mounted) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('snapshot-restore-dialog'),
        title: const Text('回滚到这份快照？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '当前的全部账目会被替换成「' + snapshot.label + '」里的状态。',
            ),
            const SizedBox(height: 10),
            Text(
              '流水  ' +
                  currentCount.toString() +
                  ' 笔  →  ' +
                  snapshot.transactionCount.toString() +
                  ' 笔',
              key: const ValueKey<String>('snapshot-restore-diff'),
              style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 10),
            Text(
              '回滚前会自动再存一份，所以反悔了还能退回来。',
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                    color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('snapshot-restore-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('snapshot-restore-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('回滚'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(snapshotListProvider.notifier)
          .restoreSnapshot(snapshot.id);
      if (!context.mounted) return;
      AppToast.success(context, '已回滚到 ' + snapshot.label);
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '回滚失败：' + error.toString());
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('snapshot-delete-dialog'),
        title: const Text('删除这份快照？'),
        content: const Text('删掉之后就再也回不到这个时间点了。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('snapshot-delete-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('snapshot-delete-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(snapshotListProvider.notifier).deleteSnapshot(snapshot.id);
  }
}
