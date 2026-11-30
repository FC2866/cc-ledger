import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../data/models/recurring_draft_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/draft_providers.dart';
import 'recurring_plan_screen.dart';

/// 待确认草稿页（指令 23 二②）。
///
/// 一整页而不是弹窗：一次可能攒了七八条（出差一周回来），
/// 弹窗里勾选 + 批量确认要滚动，不如给一页。
class DraftReviewScreen extends ConsumerStatefulWidget {
  const DraftReviewScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const DraftReviewScreen(),
      ),
    );
  }

  @override
  ConsumerState<DraftReviewScreen> createState() => _DraftReviewScreenState();
}

class _DraftReviewScreenState extends ConsumerState<DraftReviewScreen> {
  final Set<String> _selected = <String>{};
  bool _busy = false;

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _selectAll(List<RecurringDraftModel> drafts) {
    setState(() {
      if (_selected.length == drafts.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(drafts.map((RecurringDraftModel d) => d.id));
      }
    });
  }

  Future<void> _confirm(List<RecurringDraftModel> picked) async {
    if (picked.isEmpty || _busy) return;
    final int total = picked.fold<int>(
      0,
      (int sum, RecurringDraftModel d) =>
          sum + (d.type == TransactionType.transfer ? 0 : d.amountCents),
    );
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        key: const ValueKey<String>('draft-confirm-dialog'),
        title: Text('确认 ' + picked.length.toString() + ' 笔？'),
        content: Text(
          '合计 ￥' +
              Money.formatCents(total) +
              ' 会记进账本，对应周期账单的到期日一并推进到下一期。'
                  '已经记过的流水不受影响。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('draft-confirm-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('再想想'),
          ),
          FilledButton(
            key: const ValueKey<String>('draft-confirm-ok'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认记账'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final int done = await ref
          .read(recurringDraftListProvider.notifier)
          .confirmMany(picked);
      if (!mounted) return;
      setState(() => _selected.clear());
      AppToast.success(context, '已记 ' + done.toString() + ' 笔');
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '确认失败：' + error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ignore(List<RecurringDraftModel> picked) async {
    if (picked.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final int removed = await ref
          .read(recurringDraftListProvider.notifier)
          .ignoreMany(picked);
      if (!mounted) return;
      setState(() => _selected.clear());
      AppToast.info(context, '已忽略 ' + removed.toString() + ' 笔');
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '忽略失败：' + error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<RecurringDraftModel>> async =
        ref.watch(recurringDraftListProvider);
    final ThemeData theme = Theme.of(context);

    return Scaffold(
      appBar: LedgerAppBar(
        title: '待确认草稿',
        subtitle: '确认之前，账本里的钱一分不动',
        actions: <Widget>[
          // V5 一②：反向入口。在草稿页看到「房租 · 11 月」时最自然的
          // 下一步是「这条规则要不要改」，而不是退出去再翻抽屉。
          IconButton(
            key: const ValueKey<String>('draft-open-recurring'),
            tooltip: '周期账单规则',
            onPressed: () => RecurringPlanScreen.push(context),
            icon: const Icon(Icons.event_repeat_rounded),
          ),
          if (async.valueOrNull != null && async.requireValue.isNotEmpty)
            TextButton(
              key: const ValueKey<String>('draft-select-all'),
              onPressed: _busy ? null : () => _selectAll(async.requireValue),
              child: Text(
                _selected.length == async.requireValue.length ? '取消全选' : '全选',
              ),
            ),
        ],
      ),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('draft-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          key: const ValueKey<String>('draft-error'),
          child: Text('读取失败：' + error.toString()),
        ),
        data: (List<RecurringDraftModel> drafts) {
          if (drafts.isEmpty) {
            return const EmptyStateWidget(
              key: ValueKey<String>('draft-empty'),
              icon: Icons.task_alt_rounded,
              title: '没有待确认的草稿',
              hint: '周期账单到期时出现，确认前不动账本。',
            );
          }

          final List<RecurringDraftModel> picked = drafts
              .where((RecurringDraftModel d) => _selected.contains(d.id))
              .toList(growable: false);

          return Column(
            children: <Widget>[
              Expanded(
                child: ListView.separated(
                  key: const ValueKey<String>('draft-list'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  itemCount: drafts.length,
                  separatorBuilder: (BuildContext _, int __) =>
                      const SizedBox(height: 8),
                  itemBuilder: (BuildContext context, int index) {
                    final RecurringDraftModel draft = drafts[index];
                    return _DraftCard(
                      draft: draft,
                      selected: _selected.contains(draft.id),
                      onTap: _busy ? null : () => _toggle(draft.id),
                    );
                  },
                ),
              ),
              _ActionBar(
                theme: theme,
                picked: picked,
                busy: _busy,
                onConfirm: () => _confirm(picked),
                onIgnore: () => _ignore(picked),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.selected,
    required this.onTap,
  });

  final RecurringDraftModel draft;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isIncome = draft.type == TransactionType.income;
    final Color tone = isIncome ? scheme.primary : scheme.onSurface;

    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.45)
          : AppTheme.panelDecoration(scheme).color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        side: BorderSide(
          color: selected
              ? scheme.primary.withValues(alpha: 0.7)
              : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: InkWell(
        key: ValueKey<String>('draft-card-' + draft.id),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: <Widget>[
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppTheme.iconMd,
                color: selected ? scheme.primary : scheme.outline,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      draft.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _dueLabel(draft.dueAt),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                (isIncome ? '+￥' : '−￥') + draft.amountText,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: tone,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _dueLabel(int dueAtMs) {
    final DateTime due = DateTime.fromMillisecondsSinceEpoch(dueAtMs);
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime dueDay = DateTime(due.year, due.month, due.day);
    final int diffDays = today.difference(dueDay).inDays;
    final String date =
        (due.month).toString() + ' 月 ' + due.day.toString() + ' 日';
    if (diffDays == 0) return date + ' · 今天到期';
    if (diffDays == 1) return date + ' · 昨天到期';
    if (diffDays > 1) return date + ' · 已过期 ' + diffDays.toString() + ' 天';
    return date + ' · 还没到期';
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.theme,
    required this.picked,
    required this.busy,
    required this.onConfirm,
    required this.onIgnore,
  });

  final ThemeData theme;
  final List<RecurringDraftModel> picked;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onIgnore;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = theme.colorScheme;
    final bool enabled = picked.isNotEmpty && !busy;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard(scheme.brightness),
          border: Border(
            top:
                BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                key: const ValueKey<String>('draft-ignore-button'),
                onPressed: enabled ? onIgnore : null,
                child: Text(
                  picked.isEmpty
                      ? '忽略'
                      : '忽略 ' + picked.length.toString() + ' 笔',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton(
                key: const ValueKey<String>('draft-confirm-button'),
                onPressed: enabled ? onConfirm : null,
                child: Text(
                  picked.isEmpty
                      ? '确认记账'
                      : '确认 ' + picked.length.toString() + ' 笔',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
