import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/ledger_progress_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/project_calculator.dart';
import 'project_daily_chart.dart';

/// 项目详情页顶部的盈亏仪表盘（主文档 6.2 / 指令 10）。
///
/// 和 ProjectCard 的分工：
/// - 卡片是**列表里的一行**，只要回本进度；
/// - 这里是**单项目主页**，四项指标全部摊开。
///
/// 底部那块按回本口径分三种走法（见 BreakEvenBasis）：
/// - fixed（一次性投入）：未回本给进度条，已回本给勋章 + ROI + 纯利润；
/// - cumulative / mixed（持续投入）：不给进度条，给今日投入 / 今日收入 /
///   当日净额 / 累计净额 + 每日投入收入双柱图。
///
/// 为什么持续投入的项目不能给进度条：它的累计支出每天都在涨，
/// 拿净收益去比一个跟着涨的分母，条子永远贴在 0 附近。
/// 用户看到的是「干了半个月没进展」，而他其实每天都在赚钱。
///
/// 纯展示，不查库：指标由上层算好传进来。
class ProjectPnlCard extends StatelessWidget {
  const ProjectPnlCard({super.key, required this.metrics});

  final ProjectMetrics metrics;

  /// 回本绿。取主题里的收入绿（深色提亮、浅色压暗），
  /// 这样和首页收入、分析页正增长是同一个绿。
  static Color earnedColor(BuildContext context) =>
      AppTheme.incomeColor(Theme.of(context).brightness);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool earned = metrics.isBreakEven;

    return Container(
      key: const ValueKey<String>('project-pnl-card'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      // 分层交给主题：深色是色阶，浅色是白面 + hairline + 轻投影。
      // 这里原来还额外描一圈「已回本 = 绿边」，但同一个信息下面已经有
      // 勋章 + 绿字 + 进度条三条在说，再描一圈只是把卡片变成表单框。
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _Metric(
                  // fixed 口径下这一格是「开工那天投进去的那笔钱」，叫初始投入；
                  // 持续投入 / 混合口径下它只是回本线，钱是边干边花的，
                  // 再叫「初始投入」会让人以为开工当天付过一笔。
                  label: metrics.showsProgress ? '初始投入' : '回本线',
                  cents: metrics.initialInvestmentCents,
                  keyName: 'project-pnl-initial',
                ),
              ),
              Expanded(
                child: _Metric(
                  label: '累计收入',
                  cents: metrics.incomeCents,
                  keyName: 'project-pnl-income',
                  tone: MoneyTone.income,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _Metric(
                  label: '运营支出',
                  cents: metrics.expenseCents,
                  keyName: 'project-pnl-expense',
                  tone: MoneyTone.expense,
                ),
              ),
              Expanded(
                child: _Metric(
                  label: '净收益',
                  cents: metrics.netCents,
                  keyName: 'project-pnl-net',
                  // auto：正数走正文色、负数走 error。净收益为正是「不亏」，
                  // 不是「赚了一笔」，染绿会夸大。
                  tone: MoneyTone.auto,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 顺序要紧：口径判断必须排在 earned 之前。
          // 持续投入的项目也可能「已回本」，但那个已回本说的是
          // 净收益追上了回本线，跟「这笔本金收回来了」不是一回事，
          // 挂勋章会误导；给日维度数字更诚实。
          if (!metrics.showsProgress)
            _DailyBlock(metrics: metrics)
          else if (earned)
            _EarnedBlock(metrics: metrics, scheme: scheme)
          else
            _PendingBlock(metrics: metrics, scheme: scheme),
        ],
      ),
    );
  }
}

/// 未回本：进度条 + 还差多少。
class _PendingBlock extends StatelessWidget {
  const _PendingBlock({required this.metrics, required this.scheme});

  final ProjectMetrics metrics;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final double progress = metrics.progress;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LedgerProgressBar(
          barKey: const ValueKey<String>('project-pnl-progress'),
          value: progress,
          color: scheme.primary,
          height: LedgerProgressBar.thick,
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Text(
              '回本进度 ${(progress * 100).toStringAsFixed(1)}%',
              style: typography.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Text(
              '还差 ￥${Money.formatCents(metrics.remainingToBreakEvenCents)} 回本',
              key: const ValueKey<String>('project-pnl-gap'),
              style: typography.bodySmall?.copyWith(
                color: scheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 已回本：勋章 + 纯利润 + ROI。
class _EarnedBlock extends StatelessWidget {
  const _EarnedBlock({required this.metrics, required this.scheme});

  final ProjectMetrics metrics;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final Color earned = ProjectPnlCard.earnedColor(context);

    // 零投入项目没有 ROI 的定义（rawRoi 返回 null），显示「—」而不是 0.0%。
    final double? raw = metrics.rawRoi;
    final String roiText =
        raw == null ? 'ROI: —' : 'ROI: ${(raw * 100).toStringAsFixed(1)}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              key: const ValueKey<String>('project-pnl-medal'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: earned.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppTheme.radiusField),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.verified_rounded,
                    size: AppTheme.iconXs,
                    color: earned,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '已回本',
                    style: typography.labelMedium?.copyWith(
                      color: earned,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Text(
              roiText,
              key: const ValueKey<String>('project-pnl-roi'),
              style: typography.bodySmall?.copyWith(
                color: earned,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '纯利润 ￥${Money.formatCents(metrics.surplusCents)}',
          key: const ValueKey<String>('project-pnl-surplus'),
          style: typography.titleSmall?.copyWith(
            color: earned,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// 持续投入 / 混合口径：日维度看板，替代进度条。
class _DailyBlock extends StatelessWidget {
  const _DailyBlock({required this.metrics});

  final ProjectMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ProjectDailySummary(metrics: metrics),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Text(
              '每日投入 vs 收入',
              style: typography.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              '近 ${metrics.dailyPoints.length} 天',
              style: typography.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ProjectDailyChart(points: metrics.dailyPoints),
        // 口径本身也要在卡片上说一句：用户得知道自己看的不是进度条，
        // 否则会以为「这项目没有回本进度」是漏做了。
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.info_outline_rounded,
              size: AppTheme.iconXs,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                metrics.breakEvenBasis.hint,
                style: typography.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.cents,
    required this.keyName,
    this.tone = MoneyTone.neutral,
  });

  final String label;
  final int cents;
  final String keyName;
  final MoneyTone tone;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: typography.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        MoneyText(
          cents,
          textKey: ValueKey<String>(keyName),
          tone: tone,
          style: typography.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
