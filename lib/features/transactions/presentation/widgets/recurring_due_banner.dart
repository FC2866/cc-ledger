import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/network/secure_key_value_store.dart';
import '../../../../core/network/webdav_providers.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../core/money.dart';
import '../../data/models/recurring_draft_model.dart';
import '../../data/models/recurring_plan_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/draft_providers.dart';
import '../providers/recurring_due_sync.dart';
import '../providers/recurring_providers.dart';
import '../screens/draft_review_screen.dart';

/// 首页的周期账单提醒条（指令 23 二②）。
///
/// 三件事合在一个组件里，因为它们必须一起判断：
/// 1. 到期计划有多少条（规则层面「该记了」）；
/// 2. 已经铺成草稿的有多少条（具体到「这一期」的待确认项）；
/// 3. 首次进入时把到期计划铺成草稿（幂等，靠 DAO 的 existsForPlan 去重）。
///
/// 为什么在 build 里触发铺草稿而不是在启动时：草稿要跟着「今天」走，
/// App 挂后台两天再打开，到期日已经变了，启动时算的那批是过期的。
class RecurringDueBanner extends ConsumerStatefulWidget {
  const RecurringDueBanner({super.key});

  @override
  ConsumerState<RecurringDueBanner> createState() => _RecurringDueBannerState();
}

class _RecurringDueBannerState extends ConsumerState<RecurringDueBanner> {
  bool _syncing = false;

  /// 今天是否已被手动关掉。null = 还没读回来（按「没关」处理，别让横幅闪）。
  bool? _dismissed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((Duration _) => _sync());
    _readDismissed();
  }

  Future<void> _readDismissed() async {
    try {
      final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
      final String? value = await store.read(_todayKey);
      if (!mounted) return;
      setState(() => _dismissed = value == '1');
    } catch (_) {
      if (!mounted) return;
      setState(() => _dismissed = false);
    }
  }

  /// 关掉今天的提醒。
  ///
  /// 【必须带撤销】关掉一个「今天到期」的提醒，手滑的代价是忘交房租。
  /// 撤销就是删掉那个 key，横幅会在下一次重建时回来 —— 不需要额外的
  /// provider 失效，因为这一层自己 setState 就够了。
  Future<void> _dismiss() async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    setState(() => _dismissed = true);
    try {
      await store.write(_todayKey, '1');
    } catch (_) {
      // 存不下也照样隐藏：用户按了 ×，界面上就该立刻消失。
    }
    if (!mounted) return;
    // 【为什么带撤销】关掉一个「今天到期」的提醒，手滑的代价是忘交房租。
    // 抽屉里的「周期账单」入口一直还在（关的是提醒不是功能），但用户
    // 此刻不一定想得起那条路，所以给一个直接的撤销。
    AppToast.success(
      context,
      '今天不再提醒周期账单',
      actionLabel: '撤销',
      onAction: _undoDismiss,
    );
  }

  Future<void> _undoDismiss() async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    try {
      await store.delete(_todayKey);
    } catch (_) {
      // 忽略
    }
    if (!mounted) return;
    setState(() => _dismissed = false);
  }

  /// 把到期计划铺成草稿。
  ///
  /// 只在 initState 后跑一次：铺草稿会 invalidateSelf + bump 版本号，
  /// 放在 build 里会自己触发自己。第二次进页面由 provider 重算兜住。
  ///
  /// V5 三③：改走 [recurringDueSyncProvider]。横幅出现时同步一定跑过，
  /// 但用户可能在后台放了一整天再回来 —— 那时横幅是靠 build 里的
  /// 到期列表重新算出来的，而草稿还没铺。两处走同一个节流入口，
  /// 谁先到谁干活，后到的那次被 60 秒窗口挡掉，不会重复插。
  Future<void> _sync() async {
    if (_syncing || !mounted) return;
    _syncing = true;
    try {
      await ref.read(recurringDueSyncProvider).maybeSync();
    } catch (_) {
      // 铺草稿失败不该让首页红屏：横幅不显示即可，用户仍能正常记账。
    } finally {
      _syncing = false;
    }
  }

  /// 今天被用户手动关掉过（V14 / P1-1）。
  ///
  /// 【为什么是「今天」而不是「永远」】这条横幅的语义是「今天到期」，
  /// 关掉只该管今天 —— 明天它该提醒还是要提醒，否则用户一次手滑就永远
  /// 收不到周期账单的提醒，而周期账单恰恰是最容易忘的那一类。
  /// 存日期字符串而不是 bool，跨天自动失效，不需要任何定时清理。
  static const String _dismissPrefix = 'banner.recurring.dismissed.';

  String get _todayKey {
    final DateTime now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return _dismissPrefix +
        now.year.toString() +
        '-' +
        two(now.month) +
        '-' +
        two(now.day);
  }

  @override
  Widget build(BuildContext context) {
    final int pending = ref.watch(pendingDraftCountProvider).valueOrNull ?? 0;
    final List<RecurringPlanModel> due =
        ref.watch(dueRecurringPlansProvider).valueOrNull ??
            const <RecurringPlanModel>[];
    if (pending == 0 && due.isEmpty) return const SizedBox.shrink();
    if (_dismissed == true) return const SizedBox.shrink();

    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool hasDraft = pending > 0;
    final int count = hasDraft ? pending : due.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Material(
        key: const ValueKey<String>('dashboard-recurring-banner'),
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          onTap: () async {
            await DraftReviewScreen.push(context);
            // 回来后重算：确认/忽略都会改条数。
            if (mounted) ref.invalidate(pendingDraftCountProvider);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.event_available_rounded,
                  size: AppTheme.iconMd,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        hasDraft
                            ? '有 ' + count.toString() + ' 笔待确认'
                            // 【说人话（V14 / P1-3）】改之前写「1 笔周期账单
                            // 今天到期」—— 用户看到这句话的第一反应是「哪一笔？
                            // 多少钱？」，必须点进去才知道。账单名字和金额本来
                            // 就在手上（due.first 有 name 与 amountCents），
                            // 写出来这一条就自解释了。多条时只报第一笔 + 「等 N 笔」，
                            // 因为横幅只有一行，列完会挤成三行。
                            : (due.length == 1
                                ? due.first.name +
                                    ' ' +
                                    Money.formatCents(due.first.amountCents) +
                                    ' 今天到期'
                                : due.first.name +
                                    ' ' +
                                    Money.formatCents(due.first.amountCents) +
                                    ' 等 ' +
                                    due.length.toString() +
                                    ' 笔今天到期'),
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasDraft
                            ? '确认之后才记账，不确认不会动账本'
                            : (due.length == 1 ? '点一下看看要不要记这一笔' : '点一下一起看这几笔'),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: AppTheme.iconSm,
                  color: scheme.onSurfaceVariant,
                ),
                // 【可关闭（V14 / P1-1）】改之前这条横幅一旦有内容就一直挂着，
                // 用户今天已经记完房租了，它还在那儿提醒 —— 常驻的东西会被
                // 眼睛自动过滤掉，等到真该提醒的那天也就看不见了。
                // 24px 的 × 贴着右边缘，和 chevron 分开放：一个「进去」一个「走开」，
                // 挤在一起必然误触。
                SizedBox(
                  width: 32,
                  height: 32,
                  child: IconButton(
                    key: const ValueKey<String>(
                      'dashboard-recurring-banner-dismiss',
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    tooltip: '今天不再提醒',
                    icon: Icon(
                      Icons.close_rounded,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                    onPressed: _dismiss,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 把一批草稿合计成一个「分」金额。
///
/// 转账不计入合计（它不改净资产），与各处统计口径保持一致。
int draftTotalCents(Iterable<RecurringDraftModel> drafts) {
  int sum = 0;
  for (final RecurringDraftModel d in drafts) {
    if (d.type == TransactionType.transfer) continue;
    sum += d.amountCents;
  }
  return sum;
}
