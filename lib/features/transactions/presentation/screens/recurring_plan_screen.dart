import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/providers.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../data/models/recurring_plan_model.dart';
import '../providers/draft_providers.dart';
import '../providers/recurring_providers.dart';
import '../widgets/recurring_plan_editor.dart';
import 'draft_review_screen.dart';

/// AppBar 上的「待确认草稿」入口，带未读角标。
///
/// 没有草稿时它仍然显示（不隐藏）：隐藏会让入口的位置随数据跳动，
/// 用户学不会「它在右上角」。0 条时只是一个普通图标。
class _DraftEntryIcon extends StatelessWidget {
  const _DraftEntryIcon({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return IconButton(
      key: const ValueKey<String>('recurring-open-drafts'),
      tooltip: count > 0 ? '有 ' + count.toString() + ' 笔待确认' : '待确认草稿',
      onPressed: () => DraftReviewScreen.push(context),
      icon: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          const Icon(Icons.fact_check_outlined),
          if (count > 0)
            Positioned(
              right: -5,
              top: -4,
              child: Container(
                key: const ValueKey<String>('recurring-draft-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                constraints: const BoxConstraints(minWidth: 15),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
                child: Text(
                  count > 9 ? '9+' : count.toString(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onPrimary,
                    fontSize: 9,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 周期账单页（指令 22 一②）。
///
/// 一整页而不是一个弹窗：到期列表 + 全部计划 + 开关，
/// 三件事放一个弹窗里必然要滚动，不如直接给一页。
class RecurringPlanScreen extends ConsumerWidget {
  const RecurringPlanScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const RecurringPlanScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<RecurringPlanModel>> async =
        ref.watch(recurringPlanListProvider);
    final int nowMs = ref.watch(nowMsProvider)();
    final int draftCount =
        ref.watch(pendingDraftCountProvider).valueOrNull ?? 0;

    return Scaffold(
      appBar: LedgerAppBar(
        title: '周期账单',
        subtitle: '设一次，到期自己长出来',
        actions: <Widget>[
          // V5 一②：周期与草稿是一件事的两半 —— 这边定规则，那边收
          // 到期生成的待确认条目。原来两边各自独立，用户在周期页看
          // 到期列表、在抽屉深处找草稿页，得自己把两半拼起来。
          _DraftEntryIcon(count: draftCount),
          IconButton(
            key: const ValueKey<String>('recurring-add'),
            tooltip: '新建周期账单',
            onPressed: () => RecurringPlanEditor.show(context),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('recurring-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          key: const ValueKey<String>('recurring-error'),
          child: Text('读取失败：' + error.toString()),
        ),
        data: (List<RecurringPlanModel> plans) {
          if (plans.isEmpty) {
            return EmptyStateWidget(
              key: const ValueKey<String>('recurring-empty'),
              icon: Icons.event_repeat_rounded,
              title: '还没有周期账单',
              hint: '房租、会员、进货，设一次就不用重记。',
              actionLabel: '新建一个',
              onAction: () => RecurringPlanEditor.show(context),
            );
          }

          final List<RecurringPlanModel> due = plans
              .where((RecurringPlanModel p) => p.isDueAt(nowMs))
              .toList(growable: false);
          final List<RecurringPlanModel> rest = plans
              .where((RecurringPlanModel p) => !p.isDueAt(nowMs))
              .toList(growable: false);

          return ListView(
            key: const ValueKey<String>('recurring-body'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: <Widget>[
              if (due.isNotEmpty) ...<Widget>[
                _GroupLabel(
                  text: '已到期（' + due.length.toString() + '）',
                  color: Theme.of(context).colorScheme.error,
                ),
                for (final RecurringPlanModel plan in due)
                  _PlanCard(
                    plan: plan,
                    nowMs: nowMs,
                    highlighted: true,
                  ),
                const SizedBox(height: 10),
              ],
              if (rest.isNotEmpty) ...<Widget>[
                _GroupLabel(text: '全部计划（' + rest.length.toString() + '）'),
                for (final RecurringPlanModel plan in rest)
                  _PlanCard(plan: plan, nowMs: nowMs, highlighted: false),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 8),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color ?? theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _PlanCard extends ConsumerWidget {
  const _PlanCard({
    required this.plan,
    required this.nowMs,
    required this.highlighted,
  });

  final RecurringPlanModel plan;
  final int nowMs;
  final bool highlighted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool due = plan.isDueAt(nowMs);

    return Container(
      key: ValueKey<String>('recurring-card-' + plan.id),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      // 到期高亮那条红边是内容的一部分，深浅两套都要留；普通态只
      // 在浅色下留 hairline —— 深色里每张卡都描一圈，整页像表格。
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(scheme.brightness),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        border: highlighted
            ? Border.all(color: scheme.error.withValues(alpha: 0.45))
            : Border.fromBorderSide(AppTheme.hairlineBorder(scheme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      plan.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color:
                                plan.isEnabled ? null : scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plan.frequencyLabel +
                          ' · ￥' +
                          Money.formatCents(plan.amountCents) +
                          ' · ' +
                          plan.dueLabelAt(nowMs),
                      key: ValueKey<String>('recurring-subtitle-' + plan.id),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: due ? scheme.error : scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                key: ValueKey<String>('recurring-switch-' + plan.id),
                value: plan.isEnabled,
                onChanged: (bool value) => ref
                    .read(recurringPlanListProvider.notifier)
                    .setEnabled(plan.id, value),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              if (due)
                TextButton.icon(
                  key: ValueKey<String>('recurring-run-' + plan.id),
                  onPressed: () => _run(context, ref),
                  icon:
                      const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: const Text('记这一笔'),
                ),
              if (due)
                TextButton(
                  key: ValueKey<String>('recurring-skip-' + plan.id),
                  onPressed: () => _skip(context, ref),
                  child: const Text('跳过'),
                ),
              IconButton(
                key: ValueKey<String>('recurring-edit-' + plan.id),
                tooltip: '编辑',
                onPressed: () => RecurringPlanEditor.show(context, plan: plan),
                icon: const Icon(Icons.edit_outlined, size: AppTheme.iconSm),
              ),
              IconButton(
                key: ValueKey<String>('recurring-delete-' + plan.id),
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

  Future<void> _run(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(recurringPlanListProvider.notifier).runNow(plan);
      if (!context.mounted) return;
      AppToast.success(
        context,
        '已记账 ￥' + Money.formatCents(plan.amountCents),
      );
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '记账失败：' + error.toString());
    }
  }

  Future<void> _skip(BuildContext context, WidgetRef ref) async {
    await ref.read(recurringPlanListProvider.notifier).skipOnce(plan);
    if (!context.mounted) return;
    AppToast.info(context, '这一期已跳过，下次照常提醒');
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        key: const ValueKey<String>('recurring-delete-dialog'),
        title: const Text('删除周期账单'),
        content: Text('删掉「' + plan.name + '」？已经记下的流水不受影响。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('recurring-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('recurring-delete-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(recurringPlanListProvider.notifier).deletePlan(plan.id);
  }
}
