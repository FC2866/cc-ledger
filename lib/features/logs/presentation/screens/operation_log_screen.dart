import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../data/models/operation_log_model.dart';
import '../../domain/log_detail_diff.dart';
import '../../domain/log_filter.dart';
import '../../domain/log_grouper.dart';
import '../providers/log_providers.dart';

/// 操作日志（V9 二）。
///
/// 【这一页回答什么问题】「我昨天是不是误删了一笔」「上个月的预算是我改的
/// 还是它自己变的」「回滚之前账本长什么样」。这三个问题都只能靠一份
/// 时间倒序、写清动作与金额的记录回答。
///
/// 【V22 L10 起有筛选了：为什么改口】
/// 原来这里写着「不做搜索与筛选，滚比敲字快」。那在前 200 条够看的时候成立，
/// 但 L11 把分类、项目、标签的增删改也写进了日志之后，一天就能多出七八条
/// 结构变更 —— 想找「上周我是不是删过一个项目」要翻三四屏，还夹在一堆
/// 「记了一笔」中间。所以加了三个维度的组合筛选（动作 / 对象 / 时间窗），
/// 但**仍然不做关键字搜索**：日志是给人看的摘要，不是全文档案，
/// 真要做搜索得先给 summary 建索引，那是另一个工程。
///
/// 【为什么强调「只记本地」】用户会以为这类记录跟云端同步走。
/// 实际上它只在这台手机里，换机、清数据、回滚都不会跟着走 ——
/// 页面底部必须说清，否则它就成了「我以为有」的证据。
class OperationLogScreen extends ConsumerWidget {
  const OperationLogScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const OperationLogScreen(),
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        key: const ValueKey<String>('log-clear-dialog'),
        title: const Text('清空操作日志？'),
        content: const Text(
          '日志只是这台手机上的操作记录，清空它不会动到任何一笔账、'
          '任何一个账户余额。清空之后没法恢复。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('log-clear-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('log-clear-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(operationLogListProvider.notifier).clear();
    if (!context.mounted) return;
    AppToast.success(context, '日志已清空');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AsyncValue<List<OperationLogModel>> logs =
        ref.watch(operationLogListProvider);
    final LogFilter filter = ref.watch(logFilterProvider);

    return Scaffold(
      key: const ValueKey<String>('operation-log-screen'),
      appBar: LedgerAppBar(
        title: '操作日志',
        subtitle: '哪笔钱在什么时候被动过',
        actions: <Widget>[
          if ((logs.valueOrNull ?? const <OperationLogModel>[]).isNotEmpty)
            IconButton(
              key: const ValueKey<String>('log-clear-button'),
              tooltip: '清空日志',
              onPressed: () => _confirmClear(context, ref),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _LogFilterBar(filter: filter),
          Expanded(
            child: logs.when(
              loading: () => const Center(
                child: SizedBox(
                  key: ValueKey<String>('log-loading'),
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
              error: (Object error, StackTrace _) => Center(
                child: Text(
                  '日志读取失败：$error',
                  key: const ValueKey<String>('log-error'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              data: (List<OperationLogModel> rows) {
                if (rows.isEmpty) {
                  // 筛选出来的空和「一条都没有」必须分得开：前者是「这几天没有
                  // 这类操作」，后者是「这个 App 里还没发生过任何事」。
                  if (filter.isActive) {
                    return Center(
                      child: EmptyStateWidget(
                        key: const ValueKey<String>('log-filter-empty'),
                        icon: Icons.filter_alt_off_outlined,
                        title: '没有符合条件的记录',
                        hint: '换个时间窗口，或者把条件清掉看看全部。',
                        actionLabel: '清除筛选',
                        onAction: () =>
                            ref.read(logFilterProvider.notifier).reset(),
                      ),
                    );
                  }
                  return const Center(
                    child: EmptyStateWidget(
                      key: ValueKey<String>('log-empty'),
                      icon: Icons.history_rounded,
                      title: '还没有操作记录',
                      hint: '记一笔账、改一次预算、回滚一次快照，这里都会留一行。',
                    ),
                  );
                }
                final List<LogDayGroup> groups = groupLogsByDay(rows);
                return ListView.builder(
                  key: const ValueKey<String>('log-body'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  itemCount: groups.length + 1,
                  itemBuilder: (BuildContext context, int index) {
                    if (index == groups.length) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
                        child: Text(
                          '这些记录只存在这台手机上，不会同步到坚果云；'
                          '换机、清空数据或回滚快照都不会把它们带过去。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    }
                    return EntryFade(
                      index: index,
                      child: _DayBlock(
                        group: groups[index],
                        isFirst: index == 0,
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 一天一组：日期头 + 当天所有记录。
class _DayBlock extends StatelessWidget {
  const _DayBlock({required this.group, required this.isFirst});

  final LogDayGroup group;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(4, isFirst ? 4 : 18, 4, 8),
          child: Row(
            children: <Widget>[
              Text(
                group.label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${group.count} 条',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Container(
          decoration: AppTheme.panelDecoration(scheme, radius: 14),
          child: Column(
            children: <Widget>[
              for (int i = 0; i < group.logs.length; i++)
                _LogRow(
                  log: group.logs[i],
                  showDivider: i != group.logs.length - 1,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 单行日志：左侧动作色点 + 摘要 + 时间与金额。
class _LogRow extends StatelessWidget {
  const _LogRow({required this.log, required this.showDivider});

  final OperationLogModel log;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color tint = _tint(scheme);

    return Column(
      key: ValueKey<String>('log-row-${log.id}'),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                margin: const EdgeInsets.only(top: 6, right: 10),
                decoration: BoxDecoration(
                  color: tint,
                  shape: BoxShape.circle,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      log.summary,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: <Widget>[
                        Text(
                          formatLogClock(log.createdAt),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          log.action.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tint,
                          ),
                        ),
                        const Spacer(),
                        if (log.amountCents > 0)
                          MoneyText(
                            log.amountCents,
                            tone: MoneyTone.neutral,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    _LogDetailLines(detail: log.detail),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (showDivider)
          Padding(
            padding: const EdgeInsets.only(left: 31, right: 14),
            child: Container(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
      ],
    );
  }

  /// 动作色：破坏性动作用错误色，其余用主色。
  Color _tint(ColorScheme scheme) {
    if (log.action.isDestructive) return scheme.error;
    if (log.action == OperationAction.budgetSet) return scheme.tertiary;
    return scheme.primary;
  }
}

/// 「改前 → 改后」明细（V22 L12）。
///
/// 只在日志带 [OperationLogModel.detail] 且能解析出改动字段时出现。
/// 空列表时返回 [SizedBox.shrink]，不然每一行日志下面都会多出 6px 空白，
/// 一屏少看两条。
class _LogDetailLines extends StatelessWidget {
  const _LogDetailLines({required this.detail});

  final String? detail;

  @override
  Widget build(BuildContext context) {
    final List<LogDetailLine> lines = parseDetailLines(detail);
    if (lines.isEmpty) return const SizedBox.shrink();

    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Padding(
      key: const ValueKey<String>('log-detail'),
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
        decoration:
            AppTheme.insetDecoration(scheme, radius: AppTheme.radiusField),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final LogDetailLine line in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 62,
                      child: Text(
                        line.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        line.text,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 三条筛选条（V22 L10）：动作 / 对象 / 时间窗。
///
/// 【为什么是三个横排胶囊而不是一个 BottomSheet】筛选条要能被看见 ——
/// 藏在弹层里的筛选，用户永远不知道当前是「全部」还是「只看删除」，
/// 而日志页最怕的就是「我以为看到的是全部」。
///
/// 【为什么每行只放一组】320 窄屏上三个长胶囊（「删除」「账户」「近 30 天」）
/// 一排塞不下，会被压成省略号，读不出选的是哪一项。
class _LogFilterBar extends ConsumerWidget {
  const _LogFilterBar({required this.filter});

  final LogFilter filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LogFilterNotifier notifier = ref.read(logFilterProvider.notifier);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                filter.isActive ? '筛选中 · ${filter.activeCount} 个条件' : '看全部记录',
                key: const ValueKey<String>('log-filter-hint'),
                style:
                    text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const Spacer(),
              if (filter.isActive)
                TextButton(
                  key: const ValueKey<String>('log-filter-reset'),
                  onPressed: notifier.reset,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '清除',
                    style: text.labelSmall?.copyWith(color: scheme.primary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _FilterRow<OperationAction?>(
            keyPrefix: 'log-filter-action',
            values: <OperationAction?>[null, ...OperationAction.values],
            selected: filter.action,
            labelOf: (OperationAction? a) => a == null ? '全部动作' : a.label,
            onSelect: notifier.setAction,
          ),
          const SizedBox(height: 6),
          _FilterRow<OperationTarget?>(
            keyPrefix: 'log-filter-target',
            values: <OperationTarget?>[null, ...OperationTarget.values],
            selected: filter.targetType,
            labelOf: (OperationTarget? t) => t == null ? '全部对象' : t.label,
            onSelect: notifier.setTargetType,
          ),
          const SizedBox(height: 6),
          _FilterRow<LogTimeRange>(
            keyPrefix: 'log-filter-range',
            values: LogTimeRange.values,
            selected: filter.range,
            labelOf: (LogTimeRange r) => r.label,
            onSelect: notifier.setRange,
          ),
        ],
      ),
    );
  }
}

/// 一行横向滚动的胶囊组。
///
/// 用横向滚动而不是换行：动作有 12 种，换行会占掉三行、把日志列表推到
/// 屏幕外；横滑时这一条永远只占 34px，而且手指左划是「还有更多」的自然暗示。
class _FilterRow<T> extends StatelessWidget {
  const _FilterRow({
    required this.keyPrefix,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelect,
  });

  final String keyPrefix;
  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final void Function(T value) onSelect;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return SizedBox(
      height: 30,
      child: ListView.separated(
        key: ValueKey<String>('$keyPrefix-row'),
        scrollDirection: Axis.horizontal,
        itemCount: values.length,
        separatorBuilder: (BuildContext _, int __) => const SizedBox(width: 6),
        itemBuilder: (BuildContext context, int index) {
          final T value = values[index];
          final bool active = value == selected;
          return Center(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>('$keyPrefix-$index'),
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                onTap: () => onSelect(value),
                child: AnimatedContainer(
                  duration: AppTheme.motionFast,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: active
                        ? scheme.primary.withValues(alpha: 0.14)
                        : scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                    border: Border.all(
                      color: active
                          ? scheme.primary.withValues(alpha: 0.45)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    labelOf(value),
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: active ? scheme.primary : scheme.onSurfaceVariant,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
