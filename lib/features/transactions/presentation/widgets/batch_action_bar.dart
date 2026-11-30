import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/quick_pick_bar.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../data/models/account_model.dart';
import '../../data/models/category_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/account_providers.dart';
import '../providers/category_providers.dart';
import '../providers/filter_providers.dart';
import '../providers/snapshot_providers.dart';
import '../providers/transaction_providers.dart';
import '../screens/snapshot_screen.dart';

/// 批量改动对账户余额的影响（指令 22 三②）。
///
/// 【为什么要在执行前算一遍】批量改账户是「把这 20 笔从 A 挪到 B」，
/// 用户想确认的是「A 会不会变成负数」，不是「有 20 笔」。
/// 余额冲正是 DAO 在事务里做的，这里只是把同一套加减法在内存里预演一次，
/// 不写库；两边算出来的数一致才说明预演没有骗人。
class BatchBalancePreview {
  const BatchBalancePreview({required this.deltas});

  /// 账户 id → 余额变动（分）。正数增加，负数减少。
  final Map<String, int> deltas;

  bool get isEmpty => deltas.isEmpty;

  /// 只列出真正会动的账户，按变动绝对值从大到小排。
  List<MapEntry<String, int>> get entries {
    final List<MapEntry<String, int>> list = deltas.entries
        .where((MapEntry<String, int> e) => e.value != 0)
        .toList();
    list.sort((MapEntry<String, int> a, MapEntry<String, int> b) {
      return b.value.abs().compareTo(a.value.abs());
    });
    return list;
  }

  /// 按 [TransactionModel] 的规则算「这笔钱从哪个账户进出」。
  ///
  /// 与 `TransactionDao._applyBalance` 同一套符号：支出减、收入加、
  /// 转账从 accountId 出、进 targetAccountId。两边算错一个符号，
  /// 预览就会和实际结果对不上 —— 这比不给预览更糟。
  static Map<String, int> _deltasOf(TransactionModel tx) {
    final int amount = tx.amountCents;
    final String? from = tx.accountId;
    if (tx.isTransfer) {
      return <String, int>{
        if (from != null) from: -amount,
        if (tx.targetAccountId != null) tx.targetAccountId!: amount,
      };
    }
    if (from == null) return const <String, int>{};
    return <String, int>{
      from: tx.type == TransactionType.income ? amount : -amount,
    };
  }

  /// 删除一批：把每笔的影响反向抵消。
  factory BatchBalancePreview.forDelete(List<TransactionModel> rows) {
    final Map<String, int> deltas = <String, int>{};
    for (final TransactionModel tx in rows) {
      _deltasOf(tx).forEach((String id, int delta) {
        deltas[id] = (deltas[id] ?? 0) - delta;
      });
    }
    return BatchBalancePreview(deltas: deltas);
  }

  /// 把一批流水整体改挂到另一个账户。
  ///
  /// 转账不参与：转账的两个账户是它自己的语义，把它「改账户」等于
  /// 改掉一笔资金流的方向，那不是批量整理该做的事。
  factory BatchBalancePreview.forAccountChange(
    List<TransactionModel> rows,
    String newAccountId,
  ) {
    final Map<String, int> deltas = <String, int>{};
    for (final TransactionModel tx in rows) {
      if (tx.isTransfer) continue;
      final String? from = tx.accountId;
      if (from == null || from == newAccountId) continue;
      final int signed =
          tx.type == TransactionType.income ? tx.amountCents : -tx.amountCents;
      deltas[from] = (deltas[from] ?? 0) - signed;
      deltas[newAccountId] = (deltas[newAccountId] ?? 0) + signed;
    }
    return BatchBalancePreview(deltas: deltas);
  }

  /// 改归属 / 改分类不动钱，返回空预览。
  factory BatchBalancePreview.none() =>
      const BatchBalancePreview(deltas: <String, int>{});
}

/// 批量操作条（指令 22 二②）。
///
/// 四个动作：改归属 / 改账户 / 改分类 / 删除。
/// 每个动作在执行前都会先自动存一份快照（`before_batch`）——
/// 批量改二十笔账，用户事后想反悔时，逐笔改回去是不现实的，
/// 只有快照能真正救回来。
class BatchActionBar extends ConsumerStatefulWidget {
  const BatchActionBar({super.key, this.filteredCount});

  /// 列表当前处于筛选态时的总笔数（未筛选为 null）。
  ///
  /// 【为什么要这个数】批量条只报「选中 3 笔」，可如果列表本来是筛出来的
  /// 12 笔，「改账户」改的是这 3 笔还是那 12 笔，用户没法从条子上看出来。
  /// 这里只报事实，不替他做全选 —— 全选按钮在 AppBar 上，动作归动作。
  final int? filteredCount;

  @override
  ConsumerState<BatchActionBar> createState() => _BatchActionBarState();
}

class _BatchActionBarState extends ConsumerState<BatchActionBar> {
  bool _busy = false;

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) AppToast.error(context, '操作失败：' + error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 批量写之前先存档。
  ///
  /// 快照失败不阻断主操作：快照是「保险」，不该成为「前置条件」。
  Future<bool> _snapshot() async {
    try {
      await ref.read(snapshotListProvider.notifier).createSnapshot(
            reason: 'before_batch',
            label: '批量操作前自动存档',
          );
      return true;
    } catch (_) {
      // 忽略：没有快照也要让批量操作能继续。
      return false;
    }
  }

  /// 操作完成后的收尾（指令 22 三②）：说清做了什么，并给一条退路。
  ///
  /// 只给「看快照」这一个动作，不给「撤销」：真正的撤销要重放整份快照，
  /// 而快照里也包含此刻的其他改动，一键撤销比让用户自己进快照页更危险。
  void _afterBatch(String summary, {required bool snapshotSaved}) {
    if (!mounted) return;
    if (snapshotSaved) {
      AppToast.success(
        context,
        summary + '；操作前的存档已就绪',
        actionLabel: '看快照',
        onAction: () {
          if (mounted) SnapshotScreen.push(context);
        },
      );
      return;
    }
    AppToast.success(context, summary);
  }

  /// 取出这批 id 对应的流水，供余额预演使用。
  ///
  /// 优先用筛选结果：批量选择是从筛选列表里勾出来的，
  /// 用全量列表去查会漏掉「已经被筛掉但仍在选中集里」的那几笔。
  List<TransactionModel> _rowsOf(Set<String> ids) {
    final List<TransactionModel> pool =
        ref.read(filteredTransactionsProvider).valueOrNull ??
            ref.read(transactionListNotifierProvider).valueOrNull ??
            const <TransactionModel>[];
    return <TransactionModel>[
      for (final TransactionModel tx in pool)
        if (ids.contains(tx.id)) tx,
    ];
  }

  Future<void> _changeProject(Set<String> ids) async {
    final List<ProjectModel> projects = ref
        .watch(projectListNotifierProvider)
        .maybeWhen(
          data: (List<ProjectModel> all) =>
              all.where((ProjectModel p) => p.isActive).toList(growable: false),
          orElse: () => const <ProjectModel>[],
        );
    final ProjectModel? picked = await showQuickPickSheet<ProjectModel>(
      context: context,
      title: '改归属（' + ids.length.toString() + ' 笔）',
      items: <QuickPickItem<ProjectModel>>[
        for (final ProjectModel p in projects)
          QuickPickItem<ProjectModel>(
            id: p.id,
            value: p,
            label: p.name,
            icon: 'project',
            fallbackIcon: Icons.folder_outlined,
          ),
      ],
      emptyHint: '还没有项目；用下方「改为个人日常」清空归属',
    );
    if (!mounted) return;
    final bool toPersonal = picked == null;
    final bool? confirmed = await _confirm(
      toPersonal
          ? '把这 ' + ids.length.toString() + ' 笔改回「个人日常」？'
          : '把这 ' + ids.length.toString() + ' 笔归到「' + picked.name + '」？',
    );
    if (confirmed != true) return;
    await _guard(() async {
      final bool saved = await _snapshot();
      final int changed =
          await ref.read(batchActionProvider.notifier).changeProject(
                ids,
                newProjectId: picked?.id,
                clearProject: toPersonal,
              );
      if (!mounted) return;
      _afterBatch('已改 ' + changed.toString() + ' 笔归属', snapshotSaved: saved);
      ref.read(batchSelectionProvider.notifier).clear();
    });
  }

  Future<void> _changeAccount(Set<String> ids) async {
    final List<AccountModel> accounts = ref
        .watch(accountListNotifierProvider)
        .maybeWhen(
          data: (List<AccountModel> all) =>
              all.where((AccountModel a) => a.isActive).toList(growable: false),
          orElse: () => const <AccountModel>[],
        );
    final AccountModel? picked = await showQuickPickSheet<AccountModel>(
      context: context,
      title: '改账户（' + ids.length.toString() + ' 笔）',
      items: <QuickPickItem<AccountModel>>[
        for (final AccountModel a in accounts)
          QuickPickItem<AccountModel>(
            id: a.id,
            value: a,
            label: a.name,
            icon: a.icon,
            fallbackIcon: Icons.account_balance_wallet_outlined,
            hint: a.balanceText,
          ),
      ],
      emptyHint: '没有可用账户',
    );
    if (picked == null || !mounted) return;
    final List<TransactionModel> rows = _rowsOf(ids);
    final BatchBalancePreview preview =
        BatchBalancePreview.forAccountChange(rows, picked.id);
    final bool? confirmed = await _confirm(
      '把这 ' +
          ids.length.toString() +
          ' 笔的账户改成「' +
          picked.name +
          '」？两边账户余额会同步冲正。',
      preview: preview,
      previewTitle: '余额冲正预览',
    );
    if (confirmed != true) return;
    await _guard(() async {
      final bool saved = await _snapshot();
      final int changed = await ref
          .read(batchActionProvider.notifier)
          .changeAccount(ids, picked.id);
      if (!mounted) return;
      _afterBatch(
        '已改 ' + changed.toString() + ' 笔账户，余额已冲正',
        snapshotSaved: saved,
      );
      ref.read(batchSelectionProvider.notifier).clear();
    });
  }

  Future<void> _changeCategory(Set<String> ids) async {
    final List<CategoryModel> categories =
        ref.watch(categoryListNotifierProvider).maybeWhen(
              data: (List<CategoryModel> all) => all
                  .where((CategoryModel c) => !c.isArchived)
                  .toList(growable: false),
              orElse: () => const <CategoryModel>[],
            );
    final CategoryModel? picked = await showQuickPickSheet<CategoryModel>(
      context: context,
      title: '改分类（' + ids.length.toString() + ' 笔）',
      items: <QuickPickItem<CategoryModel>>[
        for (final CategoryModel c in categories)
          QuickPickItem<CategoryModel>(
            id: c.id,
            value: c,
            label: c.name,
            icon: c.icon,
            fallbackIcon: Icons.category_outlined,
            hint: c.type == CategoryType.income ? '收入' : '支出',
          ),
      ],
      emptyHint: '没有可用分类',
    );
    if (picked == null || !mounted) return;
    final bool? confirmed = await _confirm(
      '把这 ' + ids.length.toString() + ' 笔的分类改成「' + picked.name + '」？',
    );
    if (confirmed != true) return;
    await _guard(() async {
      final bool saved = await _snapshot();
      final int changed = await ref
          .read(batchActionProvider.notifier)
          .changeCategory(ids, picked.id);
      if (!mounted) return;
      _afterBatch(
        '已改 ' + changed.toString() + ' 笔分类',
        snapshotSaved: saved,
      );
      ref.read(batchSelectionProvider.notifier).clear();
    });
  }

  Future<void> _delete(Set<String> ids) async {
    final List<TransactionModel> rows = _rowsOf(ids);
    final bool? confirmed = await _confirm(
      '删掉这 ' + ids.length.toString() + ' 笔？账户余额会一并回滚，删除前会自动存一份快照。',
      preview: BatchBalancePreview.forDelete(rows),
      previewTitle: '删除后余额回滚',
    );
    if (confirmed != true) return;
    await _guard(() async {
      final bool saved = await _snapshot();
      final int removed =
          await ref.read(batchActionProvider.notifier).deleteMany(ids);
      if (!mounted) return;
      _afterBatch(
        '已删除 ' + removed.toString() + ' 笔，余额已回滚',
        snapshotSaved: saved,
      );
      ref.read(batchSelectionProvider.notifier).clear();
    });
  }

  /// 确认框。带上余额预览时，正文下面多一块「哪个账户会变成多少」。
  Future<bool?> _confirm(
    String message, {
    BatchBalancePreview? preview,
    String previewTitle = '余额影响',
  }) {
    final Map<String, String> names = ref.read(accountNameMapProvider);
    return showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final ColorScheme scheme = Theme.of(dialogContext).colorScheme;
        final TextTheme typography = Theme.of(dialogContext).textTheme;
        final List<MapEntry<String, int>> deltas =
            preview?.entries ?? const <MapEntry<String, int>>[];
        return AlertDialog(
          key: const ValueKey<String>('batch-confirm-dialog'),
          title: const Text('确认批量操作'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(message),
              if (deltas.isNotEmpty) ...<Widget>[
                const SizedBox(height: 14),
                Text(
                  previewTitle,
                  style: typography.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                for (final MapEntry<String, int> entry in deltas.take(5))
                  Padding(
                    key: ValueKey<String>(
                      'batch-preview-' + entry.key,
                    ),
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            names[entry.key] ?? '未知账户',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.bodySmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          (entry.value > 0 ? '+' : '−') +
                              '￥' +
                              Money.formatCents(entry.value.abs()),
                          style: typography.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: entry.value > 0
                                ? AppTheme.incomeColor(
                                    Theme.of(dialogContext).brightness,
                                  )
                                : scheme.error,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (deltas.length > 5)
                  Text(
                    '另有 ' + (deltas.length - 5).toString() + ' 个账户也会变动',
                    style: typography.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ],
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('batch-confirm-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey<String>('batch-confirm-ok'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final Set<String> selected = ref.watch(batchSelectionProvider);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    if (selected.isEmpty) return const SizedBox.shrink();

    return Container(
      key: const ValueKey<String>('batch-action-bar'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(
          top: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(right: 8, left: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    selected.length.toString() + ' 笔',
                    key: const ValueKey<String>('batch-count'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  if (widget.filteredCount != null) ...<Widget>[
                    const SizedBox(width: 6),
                    Text(
                      '/ 筛出 ' + widget.filteredCount.toString(),
                      key: const ValueKey<String>('batch-filtered-hint'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    _action(
                      context,
                      itemKey: 'batch-project',
                      icon: Icons.folder_outlined,
                      label: '归属',
                      onTap: _busy ? null : () => _changeProject(selected),
                    ),
                    _action(
                      context,
                      itemKey: 'batch-account',
                      icon: Icons.account_balance_wallet_outlined,
                      label: '账户',
                      onTap: _busy ? null : () => _changeAccount(selected),
                    ),
                    _action(
                      context,
                      itemKey: 'batch-category',
                      icon: Icons.category_outlined,
                      label: '分类',
                      onTap: _busy ? null : () => _changeCategory(selected),
                    ),
                  ],
                ),
              ),
            ),
            // V5 二①：删除从滚动区里拿出来，钉在最右，中间隔一道竖线。
            // 原来四个动作并排滚动，手指从「分类」滑到「删除」只差几个
            // 像素，而删除是这批动作里唯一不可撤销的那一个（快照能回滚，
            // 但那要另开页面）。隔离不是装饰，是给误触加一段物理距离。
            Container(
              key: const ValueKey<String>('batch-danger-divider'),
              width: 1,
              height: 22,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
            _action(
              context,
              itemKey: 'batch-delete',
              icon: Icons.delete_outline_rounded,
              label: '删除',
              danger: true,
              onTap: _busy ? null : () => _delete(selected),
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required String itemKey,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool danger = false,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color color = danger ? scheme.error : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: TextButton.icon(
        key: ValueKey<String>(itemKey),
        onPressed: onTap,
        icon: Icon(icon, size: AppTheme.iconSm, color: color),
        label: Text(label, style: TextStyle(color: color, fontSize: 13)),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          ),
        ),
      ),
    );
  }
}
