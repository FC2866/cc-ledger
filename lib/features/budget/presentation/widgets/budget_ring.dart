import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/ledger_progress_bar.dart';
import '../../domain/budget_pace.dart';
import '../../domain/budget_status.dart';
import '../budget_settings_screen.dart';
import '../providers/budget_providers.dart';

/// 首页摘要卡里的一行预算。
///
/// 【为什么从环形换成「大数字 + 横条」】
/// 原来是一个 52 的环，百分比字号只有 10 —— 环本身占了位置，真正的数字
/// 小到读不出来，用户扫一眼只能看见「有个圆」。改成：左边大号百分比
/// （22，w800），右边剩余金额，下面一条通宽的进度条。三件事各占一处，
/// 一眼能读全；横条还能表达环表达不了的「离满还有多远」的绝对长度感。
///
/// 【三态怎么表达】颜色 + 文案一起变：healthy 用主色，warning 用琥珀，
/// over 用 error。只靠颜色的话，色弱用户看不出 80% 与 100% 的差别；
/// 只靠文案的话，扫一眼看不出来。数字、金额、条三者同色，读起来是一件事。
class BudgetRing extends ConsumerWidget {
  const BudgetRing({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final BudgetSnapshot? snapshot =
        ref.watch(budgetSnapshotProvider).valueOrNull;

    // 未加载完 / 没设预算：给一个可点的入口，不占预算块的视觉位置。
    if (snapshot == null || snapshot.health.isUnset) {
      return _UnsetChip(scheme: scheme, theme: theme);
    }

    final Color tone = _toneOf(scheme, snapshot.health);
    final bool isOver = snapshot.health.isOver;

    // 【剩余日均】「还剩 1200」回答的是总量，「一天还能花 100」回答的是
    // 此刻该不该花。后者才是用户打开首页时真正的问题。
    //
    // 天数按「这个月还剩几天（含今天）」算，已超支或本月已过完时不给这个数
    // —— 那种情况下日均是 0 或负数，写出来只是噪声。
    final int daysLeft = remainingDaysInMonth(
      month: _monthOf(snapshot),
      now: DateTime.now(),
    );
    final int? perDay = dailyAllowanceCents(
      remainingCents: snapshot.remainingCents,
      daysLeft: daysLeft,
    );

    return InkWell(
      key: const ValueKey<String>('budget-ring'),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: () => BudgetSettingsScreen.push(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: TweenAnimationBuilder<double>(
          // 动效走 motionBase：预算块是常驻元素，每次记账都重播一段长动画
          // 会烦。200ms 刚好够让用户看见「它动了」，又不拖住下一笔输入。
          tween: Tween<double>(begin: 0, end: snapshot.progress),
          duration: AppTheme.motionBase,
          curve: AppTheme.motionCurve,
          builder: (BuildContext _, double value, Widget? __) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  // end 对齐而不是 center：百分比是大字，底边要和右边
                  // 的金额对齐，中间的小标签才浮在上半格。
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      '${(value * 100).round()}%',
                      key: const ValueKey<String>('budget-ring-percent'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: tone,
                        fontWeight: FontWeight.w800,
                        fontSize: 22,
                        height: 1.0,
                        letterSpacing: -0.6,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          isOver ? '本月超支' : '本月预算',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          isOver
                              ? '+￥' +
                                  Money.formatCents(
                                    snapshot.remainingCents.abs(),
                                  )
                              : '剩 ￥' +
                                  Money.formatCents(snapshot.remainingCents),
                          key: const ValueKey<String>('budget-ring-remaining'),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: tone,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        // 第三行只在有意义时出现（超支 / 本月已过完都不画）。
                        // 它比上一行更小更淡：这是注解，不是第二个数字。
                        if (perDay != null) ...<Widget>[
                          const SizedBox(height: 1),
                          Text(
                            '日均 ' +
                                Money.formatCents(perDay) +
                                ' · ' +
                                daysLeft.toString() +
                                ' 天',
                            key: const ValueKey<String>('budget-ring-daily'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              // 【≤11px 必须 w500（V14 补齐 V4 方案的坑 4）】
                              // 小字号 + w400 在深色底上笔画会断，
                              // 「日均 · 12 天」会糊成一条。
                              fontWeight: FontWeight.w500,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                LedgerProgressBar(
                  barKey: const ValueKey<String>('budget-ring-bar'),
                  value: value,
                  color: tone,
                  height: LedgerProgressBar.thick,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 从快照的 'YYYY-MM' 还原成那个月的 1 日。
///
/// 解析失败时退回「现在」—— 宁可让日均按本月算，也不要因为一个字符串
/// 让整个块画不出来。
DateTime _monthOf(BudgetSnapshot snapshot) {
  final List<String> parts = snapshot.month.split('-');
  if (parts.length != 2) return DateTime.now();
  final int? year = int.tryParse(parts[0]);
  final int? month = int.tryParse(parts[1]);
  if (year == null || month == null || month < 1 || month > 12) {
    return DateTime.now();
  }
  return DateTime(year, month);
}

Color _toneOf(ColorScheme scheme, BudgetHealth health) {
  switch (health) {
    case BudgetHealth.over:
      return scheme.error;
    case BudgetHealth.warning:
      return const Color(0xFFE0A030);
    case BudgetHealth.healthy:
    case BudgetHealth.unset:
      return scheme.primary;
  }
}

/// 没设预算时的入口。刻意做得很轻 —— 没设预算是常态，
/// 不该在首页抢走收支数字的位置。
class _UnsetChip extends StatelessWidget {
  const _UnsetChip({required this.scheme, required this.theme});

  final ColorScheme scheme;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const ValueKey<String>('budget-ring-unset'),
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      onTap: () => BudgetSettingsScreen.push(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.insetFill(scheme),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          border: Border.fromBorderSide(AppTheme.hairlineBorder(scheme)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.donut_small_outlined,
                size: AppTheme.iconXs, color: scheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              '设个预算',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
