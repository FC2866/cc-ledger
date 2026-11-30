import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/analytics.dart';

/// 跨月对比（指令 22 四②）：把连续几个月的收支并排摊开。
///
/// 【为什么不复用上面的趋势图】
/// 趋势图回答的是「方向」—— 两根柱子谁高谁低，一眼就够，具体多少钱看不清，
/// 也不该看清。跨月对比回答的是「具体数字」：上上个月到底花了多少、
/// 结余是正是负、这个月比上个月多花了几百。同一份数据，两个问题，
/// 挤在一张图上必然两头都不好用。
///
/// 【为什么最近的月在最上面】
/// 复盘时人的注意力从「这个月」开始往回看。按时间正序排的话，
/// 最关心的一行永远在最底下，还得先滑一下。
class MonthCompareGrid extends StatelessWidget {
  const MonthCompareGrid({super.key, required this.points});

  /// 从旧到新排列的月份点（与 [Analytics.monthlyTrend] 的输出一致）。
  final List<MonthPoint> points;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const EmptyStateWidget(
        key: ValueKey<String>('analytics-month-compare-empty'),
        icon: Icons.calendar_month_rounded,
        title: '还没有可对比的月份',
        hint: '记满两个月，这里逐月列出收支和结余。',
        compact: true,
      );
    }

    // 全部月份都是空的（比如刚装好 App 就点进来）时，逐行列出六个「0 笔」
    // 比空态更让人困惑：会以为数据丢了。这种情况直接给空态。
    final bool allEmpty = points.every((MonthPoint p) => p.isEmpty);
    if (allEmpty) {
      return const EmptyStateWidget(
        key: ValueKey<String>('analytics-month-compare-empty'),
        icon: Icons.calendar_month_rounded,
        title: '最近几个月还没有流水',
        hint: '记满两个月，这里逐月列出收支和结余。',
        compact: true,
      );
    }

    final List<MonthPoint> rows = points.reversed.toList();
    return Column(
      key: const ValueKey<String>('analytics-month-compare'),
      children: <Widget>[
        for (int i = 0; i < rows.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 6),
          // 逐行错开淡入（A3）：这一块有 6 行，整块一起出现像一次性刷屏；
          // 位移取 0.02 —— 卡片行只该「落下来一点」，不该飞进来。
          EntryFade(
            index: i,
            slide: 0.02,
            child: _MonthRow(point: rows[i], isLatest: i == 0),
          ),
        ],
      ],
    );
  }
}

class _MonthRow extends StatelessWidget {
  const _MonthRow({required this.point, required this.isLatest});

  final MonthPoint point;

  /// 最新一个月：给一层浅底，让「当前在看哪个月」不需要读文字。
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    return Container(
      key: ValueKey<String>('analytics-month-row-' + _stamp(point)),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: isLatest ? scheme.primary.withValues(alpha: 0.06) : null,
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                _label(point),
                style: typography.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: isLatest ? scheme.primary : null,
                ),
              ),
              const Spacer(),
              Text(
                point.isEmpty ? '没有流水' : point.count.toString() + ' 笔',
                style: typography.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              _Cell(
                label: '收入',
                cents: point.incomeCents,
                color: AppTheme.incomeColor(Theme.of(context).brightness),
              ),
              _Cell(
                  label: '支出', cents: point.expenseCents, color: scheme.error),
              _Cell(
                label: '结余',
                cents: point.netCents,
                // 结余不按正负染色会看不出盈亏：支出染红是「花出去的钱」，
                // 结余染红是「这个月白干了」，同一件事的两种语气。
                color: point.netCents >= 0
                    ? AppTheme.incomeColor(Theme.of(context).brightness)
                    : scheme.error,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 「26年11月」：两位年份足够区分，四位会把这一行挤窄。
  static String _label(MonthPoint point) {
    final String year = (point.year % 100).toString().padLeft(2, '0');
    return year + '年' + point.month.toString() + '月';
  }

  /// 行 key 用「年月」而不是下标：翻月时下标会整体平移，
  /// 用下标做 key 会让 Flutter 以为每一行都换了内容，动画会乱跳。
  static String _stamp(MonthPoint point) =>
      point.year.toString() + point.month.toString().padLeft(2, '0');
}

class _Cell extends StatelessWidget {
  const _Cell({required this.label, required this.cents, required this.color});

  final String label;
  final int cents;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: typography.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          MoneyText(
            cents,
            // 结余是余额类数字：负数用 U+2212 写在 ￥ 前面（−￥250.00），
            // 和摘要卡的「资产结余」保持同一种排版。
            sign: MoneySign.negativeOnly,
            fitted: false,
            maxLines: 1,
            color: color,
            style: typography.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
