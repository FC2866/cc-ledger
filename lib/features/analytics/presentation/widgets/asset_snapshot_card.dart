import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/domain/net_worth.dart';
import '../../../transactions/presentation/providers/account_providers.dart';
import '../../domain/analytics.dart';

/// 复盘页的资产快照（V20 / I2）。
///
/// 【为什么复盘页要有这一段】改之前复盘页只有「钱花在哪」：趋势、构成、
/// 对比、排行、逐月。可用户翻到这里时心里问的往往是另一个问题 ——
/// 「我这半年到底是变富了还是变穷了」。前者是流量（这段时间进出多少），
/// 后者是存量（现在手上还有多少）。只有流量没有存量，看不出一分钱
/// 到底有没有留下来。
///
/// 【为什么不直接把首页那张摘要卡搬过来】那张卡回答的是「这个月」，
/// 跟着 dashboardMonthProvider 走，还有迷你折线和预算块。复盘页跟着
/// analyticsSpanProvider 走（月 / 年两档），搬过来会有两个月份状态打架。
/// 这里只要「净值 + 拆成资产与负债 + 本期净变化」，四行就够。
class AssetSnapshotCard extends ConsumerWidget {
  const AssetSnapshotCard({
    super.key,
    required this.period,
    required this.periodLabel,
  });

  /// 当前口径下这一期的收支（月口径是本月的 MonthPoint，年口径是整年）。
  ///
  /// 为 null 表示还在算 —— 那时标题写出来但数字留白，不画一个假的 0。
  final MonthPoint? period;

  /// 「本月」或「2026 年」—— 说明 [period] 说的是哪一段。
  final String periodLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final AsyncValue<List<AccountModel>> accountsAsync =
        ref.watch(accountListNotifierProvider);

    // 【加载态不画 0】账户表还没读出来时净值是 0，那是「还没来」不是
    // 「一无所有」。首页那张卡为这件事专门留了 '--' 占位，这里同样。
    final bool loading = accountsAsync.isLoading;
    final NetWorth netWorth = accountsAsync.valueOrNull == null
        ? NetWorth.empty
        : NetWorth.fromAccounts(accountsAsync.valueOrNull!);

    return Container(
      key: const ValueKey<String>('analytics-asset-card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '现在手上',
                style: typography.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
              const Spacer(),
              // 账户数放右边：它解释「这个数字是几个账户加起来的」，
              // 是注解，不该和净值抢同一行左侧。
              Text(
                loading
                    ? ''
                    : netWorth.assetCount.toString() +
                        ' 个账户 · ' +
                        netWorth.liabilityCount.toString() +
                        ' 个欠款',
                style: typography.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          loading
              ? Text(
                  '--',
                  key: const ValueKey<String>('analytics-asset-net'),
                  style:
                      (typography.headlineSmall ?? const TextStyle()).copyWith(
                    fontSize: AppTheme.fontSizeMetric,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                )
              : MoneyText(
                  netWorth.totalCents,
                  key: const ValueKey<String>('analytics-asset-net'),
                  tone: netWorth.isPositive
                      ? MoneyTone.neutral
                      : MoneyTone.expense,
                  sign: MoneySign.negativeOnly,
                  style:
                      (typography.headlineSmall ?? const TextStyle()).copyWith(
                    fontSize: AppTheme.fontSizeMetric,
                    fontWeight: FontWeight.w800,
                  ),
                ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _AssetCell(
                  label: '资产',
                  cents: netWorth.assetCents,
                  loading: loading,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AssetCell(
                  label: '负债',
                  cents: netWorth.liabilityCents,
                  loading: loading,
                  color: netWorth.liabilityCents > 0
                      ? scheme.error
                      : scheme.onSurface,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AssetCell(
                  label: periodLabel + '结余',
                  cents: period?.netCents ?? 0,
                  loading: period == null,
                  color: (period?.netCents ?? 0) >= 0
                      ? AppTheme.incomeColor(Theme.of(context).brightness)
                      : scheme.error,
                  signed: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 三个小格子。故意不画槽底：一排三个 8 号字压在槽里会变成三张卡，
/// 这块本身已经是卡片了。
class _AssetCell extends StatelessWidget {
  const _AssetCell({
    required this.label,
    required this.cents,
    required this.loading,
    required this.color,
    this.signed = false,
  });

  final String label;
  final int cents;
  final bool loading;
  final Color color;

  /// 结余那格带符号：+ 和 − 是这条信息本身，不靠颜色单独承担。
  final bool signed;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typography.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
          ),
        ),
        const SizedBox(height: 2),
        if (loading)
          Text(
            '--',
            style: typography.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          )
        else
          MoneyText(
            cents,
            tone: MoneyTone.neutral,
            color: color,
            sign: signed ? MoneySign.always : MoneySign.none,
            style: typography.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }
}
