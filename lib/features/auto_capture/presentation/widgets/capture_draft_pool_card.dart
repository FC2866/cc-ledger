import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/screens/add_transaction_screen.dart';
import '../../domain/capture_draft_pool.dart';
import '../../domain/models/capture_candidate.dart';
import '../providers/auto_capture_providers.dart';

/// 待确认草稿池（阶段三）。
///
/// 【它跟上面那张待确认卡的分工】那张卡是「刚刚捕获的最新一笔」，只有一份；
/// 这张是「攒下来的所有还没记的」，可能好几条。前者要最显眼，后者要能展开。
///
/// 【为什么默认收起】池子里经常是空的，或者只有一条 —— 常驻展开会一直占
/// 两三行的高度，把消息流往下挤。收起时只留一行「待确认 · 3 笔」，
/// 一行就够说明「有几件事等你」。
class CaptureDraftPoolCard extends ConsumerStatefulWidget {
  const CaptureDraftPoolCard({super.key});

  @override
  ConsumerState<CaptureDraftPoolCard> createState() =>
      _CaptureDraftPoolCardState();
}

class _CaptureDraftPoolCardState extends ConsumerState<CaptureDraftPoolCard> {
  bool _expanded = false;
  bool _busy = false;

  Future<void> _confirm(CaptureDraft draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(autoCaptureControllerProvider).confirm(draft);
      if (!mounted) return;
      AppToast.success(context, '已记上一笔');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ignore(CaptureDraft draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(autoCaptureControllerProvider).dismiss(draft);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 微调：带着草稿进记账页，改完保存等于落库。
  ///
  /// 【为什么不在这里弹个分类选择器】金额、分类、账户、日期、备注、
  /// 项目六样都可能要改，自己搭一个弹层就是第二个记账页 —— 两套校验、
  /// 两套默认值、两处会跑偏。记账页本来就能预填，直接复用它。
  Future<void> _edit(CaptureDraft draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    bool saved = false;
    try {
      final bool? result = await AddTransactionScreen.push(
        context,
        initialType:
            draft.isExpense ? TransactionType.expense : TransactionType.income,
        initialAmountCents: draft.amountCents,
        initialCategoryId: draft.categoryId,
        initialAccountId: draft.accountId,
        initialNote: draft.note.isEmpty ? null : draft.note,
      );
      saved = result == true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!saved || !mounted) return;
    // 已经在记账页落库：这条草稿只负责让路，不能再确认一次。
    await ref.read(autoCaptureControllerProvider).dismiss(draft);
  }

  /// 批量确认。
  ///
  /// 【为什么必须先弹一次确认】这是本功能里唯一「一次点下去写好几笔账」
  /// 的动作。误触的代价不是多删一条，而是账本里凭空多出四五条真流水，
  /// 用户得一条条翻出来删。确认框只问一次，但一定要问。
  Future<void> _confirmAll(List<CaptureDraft> drafts) async {
    if (_busy || drafts.isEmpty) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        key: const ValueKey<String>('auto-capture-pool-confirm-all-dialog'),
        title: Text('一次记上 ${drafts.length} 笔？'),
        content: const Text('金额都已经认出来了。记完可以在流水里逐条改。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('auto-capture-pool-confirm-all-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('再看看'),
          ),
          FilledButton(
            key: const ValueKey<String>('auto-capture-pool-confirm-all-ok'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('全记上'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final CaptureBatchResult result =
          await ref.read(autoCaptureControllerProvider).confirmBatch(drafts);
      if (!mounted) return;
      if (result.committed == 0) {
        AppToast.error(context, '一笔都没记上，检查一下账户');
      } else if (result.failed == 0) {
        AppToast.success(context, '已记上 ${result.committed} 笔');
      } else {
        // 【为什么把失败数说出来】批量里最坏的情况是「部分成功」。
        // 只报成功数会让用户以为全记上了，剩下那几笔永远躺在池子里。
        AppToast.info(
          context,
          '记上 ${result.committed} 笔，${result.failed} 笔没记成',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<CaptureDraftPool> async =
        ref.watch(captureDraftPoolProvider);
    final CaptureDraftPool pool = async.valueOrNull ?? CaptureDraftPool.empty;
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;

    // 【空的就不占位】池子空时这一块高度为 0，不画边框也不留白。
    return AnimatedSize(
      duration: motionDuration(context, AppTheme.motionBase),
      curve: AppTheme.motionCurve,
      alignment: Alignment.topCenter,
      child: pool.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Container(
                key: const ValueKey<String>('auto-capture-pool-card'),
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                decoration: AppTheme.insetDecoration(
                  scheme,
                  radius: AppTheme.radiusCard,
                  darkAlpha: dark ? 0.45 : 0.35,
                ),
                child: Column(
                  // 【同 pending_capture_card 的教训】外层一旦有界高度，
                  // Column 默认 max 会把这张卡拉成一屏高，底下一大片空底。
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    InkWell(
                      key: const ValueKey<String>('auto-capture-pool-toggle'),
                      borderRadius: BorderRadius.circular(AppTheme.radiusField),
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.inbox_outlined,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '待确认 ${pool.length} 笔',
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontSize: AppTheme.fontSizeLabel + 1,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '没落库的都在这',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: AppTheme.fontSizeLabel - 1,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            AnimatedRotation(
                              turns: _expanded ? 0.5 : 0,
                              duration: motionDuration(
                                context,
                                AppTheme.motionFast,
                              ),
                              child: Icon(
                                Icons.expand_more_rounded,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_expanded) ...<Widget>[
                      const SizedBox(height: 6),
                      for (int i = 0; i < pool.drafts.length; i++)
                        _PoolRow(
                          draft: pool.drafts[i],
                          index: i,
                          busy: _busy,
                          onConfirm: _confirm,
                          onEdit: _edit,
                          onIgnore: _ignore,
                        ),
                      if (pool.drafts.length > 1) ...<Widget>[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerRight,
                          child: PressableScale(
                            scale: AppTheme.pressScaleSmall,
                            child: InkWell(
                              key: const ValueKey<String>(
                                'auto-capture-pool-commit-all',
                              ),
                              onTap:
                                  _busy ? null : () => _confirmAll(pool.drafts),
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusPill,
                              ),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  6,
                                  12,
                                  6,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(
                                    alpha: dark ? 0.22 : 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.radiusPill,
                                  ),
                                ),
                                child: Text(
                                  '全部记上（${pool.drafts.length}）',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    fontSize: AppTheme.fontSizeLabel,
                                    fontWeight: FontWeight.w600,
                                    height: 1.1,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}

/// 池子里的一行：金额 + 副标题 + 三颗小动作。
class _PoolRow extends StatelessWidget {
  const _PoolRow({
    required this.draft,
    required this.index,
    required this.busy,
    required this.onConfirm,
    required this.onEdit,
    required this.onIgnore,
  });

  final CaptureDraft draft;
  final int index;
  final bool busy;
  final Future<void> Function(CaptureDraft) onConfirm;
  final Future<void> Function(CaptureDraft) onEdit;
  final Future<void> Function(CaptureDraft) onIgnore;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        key: ValueKey<String>('auto-capture-pool-row-$index'),
        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.03),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 【窄屏必须分成两行】「金额 + 待核胶囊 + 三颗按钮」一行要
            // 248pt，320 宽实到 212，溢出 36pt —— 黄黑条正好压在「忽略」上。
            // 390 宽能放下，所以只在 260 以下换行：宽屏保持紧凑一行，
            // 窄屏宁可多一行高。
            LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints box) {
                final Widget amount = Text(
                  (draft.isExpense ? '-' : '+') +
                      '¥${Money.formatCents(draft.amountCents)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: AppTheme.fontSizeCardTitle,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                    color: draft.isExpense ? scheme.onSurface : scheme.primary,
                  ),
                );
                final Widget? badge = draft.needsReview
                    ? Container(
                        padding: const EdgeInsets.fromLTRB(6, 1, 6, 1),
                        decoration: BoxDecoration(
                          color: scheme.tertiary.withValues(
                            alpha: dark ? 0.22 : 0.16,
                          ),
                          borderRadius: BorderRadius.circular(
                            AppTheme.radiusPill,
                          ),
                        ),
                        child: Text(
                          '待核',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: AppTheme.fontSizeLabel - 2,
                            fontWeight: FontWeight.w600,
                            color: scheme.tertiary,
                          ),
                        ),
                      )
                    : null;
                final List<Widget> actions = <Widget>[
                  _MiniAction(
                    label: '记一笔',
                    actionKey: 'auto-capture-pool-confirm-$index',
                    primary: true,
                    onTap: busy ? null : () => onConfirm(draft),
                  ),
                  const SizedBox(width: 6),
                  _MiniAction(
                    label: '改',
                    actionKey: 'auto-capture-pool-edit-$index',
                    onTap: busy ? null : () => onEdit(draft),
                  ),
                  const SizedBox(width: 6),
                  _MiniAction(
                    label: '忽略',
                    actionKey: 'auto-capture-pool-ignore-$index',
                    onTap: busy ? null : () => onIgnore(draft),
                  ),
                ];
                if (box.maxWidth >= 260) {
                  return Row(
                    children: <Widget>[
                      amount,
                      const SizedBox(width: 8),
                      if (badge != null) badge,
                      const Spacer(),
                      ...actions,
                    ],
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        amount,
                        const SizedBox(width: 8),
                        if (badge != null) badge,
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: actions,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 3),
            Text(
              _subtitleOf(draft),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: AppTheme.fontSizeLabel,
                height: 1.3,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 副标题：分类 · 账户 · 备注，再接一句为什么它是「待核」。
  ///
  /// 【为什么把 pendingReason 带上】「待核」两个字本身不说明任何事，
  /// 用户得知道是「金额不唯一」还是「缺分类」—— 前者要选金额，
  /// 后者只要点一下分类，处理成本差十倍。
  static String _subtitleOf(CaptureDraft draft) {
    final List<String> parts = <String>[];
    final String? category = draft.categoryName;
    final String? account = draft.accountName;
    if (category != null && category.isNotEmpty) parts.add(category);
    if (account != null && account.isNotEmpty) parts.add(account);
    if (draft.note.isNotEmpty) parts.add(draft.note);
    final String head = parts.isEmpty ? '没认出分类与账户' : parts.join(' · ');
    final String? reason = draft.pendingReason;
    if (reason != null && reason.isNotEmpty) return '$head · $reason';
    return head;
  }
}

/// 一行里的一颗极小按钮。
///
/// 【为什么不用 TextButton】三颗并排要等高、等圆角、等内距，
/// TextButton 自带的 minimumSize 与 padding 在每个主题下都不一样。
class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.label,
    required this.actionKey,
    this.primary = false,
    this.onTap,
  });

  final String label;
  final String actionKey;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool enabled = onTap != null;
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: InkWell(
          key: ValueKey<String>(actionKey),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          child: Container(
            padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
            decoration: BoxDecoration(
              color: primary
                  ? scheme.primary
                  : scheme.onSurface.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: AppTheme.fontSizeLabel - 1,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    color: primary ? scheme.onPrimary : scheme.onSurface,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
