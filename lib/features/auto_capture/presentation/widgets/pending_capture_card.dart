import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/screens/add_transaction_screen.dart';
import '../../data/capture_channel.dart';
import '../../domain/models/capture_candidate.dart';
import '../providers/auto_capture_providers.dart';

/// 待确认的一笔：原生捕获 + 解析出来的草稿，等用户点一下。
///
/// 【为什么这个卡片必须存在于 App 内】悬浮框要有悬浮窗权限，而且用户
/// 付款完往往直接切回桌面 —— 那张框 12 秒后自己收掉。如果 App 里没有
/// 这一处，那一笔就彻底丢了：用户根本不知道刚才采到过什么。
///
/// 【为什么它长在「聊聊」页顶部】这一页本来就是「我说一句 / 它给我一个
/// 待办」的地方，待确认的捕获与草稿卡片是同一种东西。放首页会跟概览卡
/// 抢最上面那一屏；放设置页则太深，用户不会往下翻。
class PendingCaptureCard extends ConsumerStatefulWidget {
  const PendingCaptureCard({super.key});

  @override
  ConsumerState<PendingCaptureCard> createState() => _PendingCaptureCardState();
}

class _PendingCaptureCardState extends ConsumerState<PendingCaptureCard> {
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

  Future<void> _dismiss(CaptureDraft draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(autoCaptureControllerProvider).dismiss(draft);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 改详情：带着金额与已识别的分类/账户进记账页。
  ///
  /// 【为什么要区分返回 true 和 false】用户可能在记账页里按了保存，
  /// 也可能按返回退出来。前者已经落库了，这份草稿再留着就会重复记；
  /// 后者说明他还没想好，草稿得原样留在卡片上等他回来。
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
    // 已经在记账页落库了：这里的草稿只负责让路，不能再走 confirm。
    await ref.read(autoCaptureControllerProvider).dismiss(draft);
  }

  @override
  Widget build(BuildContext context) {
    final CaptureDraft? draft = ref.watch(pendingCaptureProvider);
    final bool needsEdit = ref.watch(captureNeedsEditProvider);
    // 【为什么要显示「悬浮框没弹出来」】用户是在付款页什么都没看到的情况下
    // 回到 App 才见到这张卡的。不写一句原因，他会以为功能时灵时不灵。
    // 这句话把"为什么没在付款页问我"变成"因为没有悬浮窗权限"。
    final CaptureOverlayResult? overlay =
        ref.watch(captureOverlayNoticeProvider);
    final String? overlayHint =
        overlay != null && !overlay.shown ? overlay.label : null;
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;

    // 【为什么套 AnimatedSize 而不是 AnimatedSwitcher】卡片出现/消失时
    // 下方的消息流要平滑让位。Switcher 会把整张卡重播一次淡入，
    // 而这里只关心高度变化 —— 内容本来就只在两种状态之间切。
    return AnimatedSize(
      duration: motionDuration(context, AppTheme.motionBase),
      curve: AppTheme.motionCurve,
      alignment: Alignment.topCenter,
      child: draft == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Container(
                key: const ValueKey<String>('auto-capture-pending-card'),
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
                decoration: AppTheme.tintedPanelDecoration(
                  scheme,
                  radius: AppTheme.radiusCard,
                  tint: scheme.primary,
                ),
                // 【mainAxisSize.min 不能省】Column 默认 max —— 只要外面给的
                // 高度是有界的（截图宿主、弹层、将来任何把它塞进 Expanded 的
                // 地方），卡片就会被拉成一屏高：内容只占上面一小截，底下一大片
                // 空底，看着像渲染坏了。真实页面里它挂在高度无界的 Column 上，
                // 这个差别不会现形，正因如此它更必须写死。
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.fromLTRB(7, 2, 7, 2),
                          decoration: BoxDecoration(
                            color: (draft.isExpense
                                    ? scheme.error
                                    : scheme.primary)
                                .withValues(alpha: dark ? 0.20 : 0.14),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusPill),
                          ),
                          child: Text(
                            draft.isExpense ? '自动捕获 · 支出' : '自动捕获 · 收入',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: AppTheme.fontSizeLabel - 1,
                              fontWeight: FontWeight.w600,
                              color: draft.isExpense
                                  ? scheme.error
                                  : scheme.primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (needsEdit)
                          Text(
                            '在等你补分类',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: AppTheme.fontSizeLabel - 1,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (draft.isExpense ? '-' : '+') +
                          '¥${Money.formatCents(draft.amountCents)}',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: AppTheme.fontSizeMetric,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                        color:
                            draft.isExpense ? scheme.onSurface : scheme.primary,
                      ),
                    ),
                    if (overlayHint != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          Icon(
                            Icons.notifications_off_outlined,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '悬浮框没弹出来：' + overlayHint,
                              key: const ValueKey<String>(
                                'auto-capture-pending-overlay-hint',
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: AppTheme.fontSizeLabel - 1,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      _subtitleOf(draft),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: AppTheme.fontSizeLabel + 1,
                        height: 1.35,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        _CardAction(
                          label: '记一笔',
                          primary: true,
                          actionKey: 'auto-capture-pending-confirm',
                          onTap: _busy ? null : () => _confirm(draft),
                        ),
                        const SizedBox(width: 8),
                        _CardAction(
                          label: '改详情',
                          actionKey: 'auto-capture-pending-edit',
                          onTap: _busy ? null : () => _edit(draft),
                        ),
                        const SizedBox(width: 8),
                        _CardAction(
                          label: '忽略',
                          actionKey: 'auto-capture-pending-ignore',
                          onTap: _busy ? null : () => _dismiss(draft),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  String _subtitleOf(CaptureDraft draft) {
    final List<String> parts = <String>[];
    final String? category = draft.categoryName;
    final String? account = draft.accountName;
    if (category != null && category.isNotEmpty) parts.add(category);
    if (account != null && account.isNotEmpty) parts.add(account);
    if (draft.note.isNotEmpty) parts.add(draft.note);
    if (parts.isEmpty) return '没认出分类与账户，点「改详情」补一下';
    return parts.join(' · ');
  }
}

/// 卡片里的一颗扁按钮。
///
/// 【为什么不用 TextButton】三颗并排要等高、等圆角、等内距，TextButton
/// 自带的 minimumSize 与 padding 在每个主题下都不一样，摆一起会歪。
class _CardAction extends StatelessWidget {
  const _CardAction({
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
    final Color fg = primary ? scheme.onPrimary : scheme.onSurface;
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: InkWell(
          key: ValueKey<String>(actionKey),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
            decoration: BoxDecoration(
              color: primary
                  ? scheme.primary
                  : scheme.onSurface.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontSize: AppTheme.fontSizeLabel + 1,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    color: fg,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
