import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/ledger_progress_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../data/models/project_model.dart';
import '../../domain/project_calculator.dart';

/// 项目看板里的单张卡片（主文档 6.2）。
///
/// 卡片只做展示，不自己查库：指标由上层一次性批量算好传进来，
/// 列表滚动时不会有任何 IO。
class ProjectCard extends StatelessWidget {
  const ProjectCard({
    super.key,
    required this.project,
    required this.metrics,
    this.onTap,
    this.onLongPress,
  });

  final ProjectModel project;
  final ProjectMetrics metrics;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    final bool earned = metrics.isBreakEven;
    final double progress = metrics.progress;
    // 只有一次性投入的项目才画回本进度条（见 BreakEvenBasis 的注释）。
    // 持续投入的项目在列表里给一行日维度数字：它在列表里占地有限，
    // 画不下双柱图，但「今天投了多少、收了多少」这两个数已经能说明状态。
    final bool showProgress = metrics.showsProgress;
    final Color earnedGreen =
        AppTheme.incomeColor(Theme.of(context).brightness);
    final Color progressColor = earned ? earnedGreen : scheme.primary;
    final Color identity = _identityOf(context, project.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Material(
        // 浅色下 highest 比页面更暗，直接铺上去卡片会「消失」；
        // 用面板面（浅色 = 白卡 + hairline，深色 = 亮一级色阶）。
        color: AppTheme.panelDecoration(scheme, radius: 16).color,
        // 只给 shape，不再同时给 borderRadius —— Material 断言两者互斥
        // （shape != null && borderRadius != null 直接抛）。边框画在 shape 的 side 上，
        // 圆角也只声明一次，免得两处各写一个 16 以后改不动。
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          side: Theme.of(context).brightness == Brightness.dark
              ? BorderSide.none
              : BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
        ),
        child: PressableScale(
          scale: AppTheme.pressScaleCard,
          child: InkWell(
            key: ValueKey<String>('project-card-${project.id}'),
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              // 【为什么不描边】
              // 原来「已回本」的卡套一圈绿描边（progressColor α0.45），
              // 叠上绿色进度条和绿色「已回本」胶囊，三层绿挤在一张卡上，
              // 深色底像被荧光笔框了一遍。状态已由胶囊和进度条说清楚，
              // 卡面靠 surfaceContainerHighest 比页面亮一级分层即可。
              // 【V17 身份色】同一张灰卡铺九张，列表滑起来分不出谁是谁。
              // 给每个项目从 id 派生一个稳定色相，沿左上→右下铺一层极淡的
              // 洗底（深色 0.10 → 0.02，浅色 0.07 → 0）。它只负责「这张卡
              // 和上一张不是同一个项目」，不负责表达状态 —— 状态仍由进度条
              // 和胶囊说，两种信息不共用一套颜色。
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(
                  Radius.circular(AppTheme.radiusCard),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    identity.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.10
                          : 0.07,
                    ),
                    identity.withValues(alpha: 0.0),
                  ],
                  stops: const <double>[0, 0.85],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      // 首字头像：名字的第一个字压在身份色底上。比图标更省
                      // 认知 —— 用户扫的是自己的项目名，不是我们的插画。
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: identity.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(
                            AppTheme.radiusField,
                          ),
                        ),
                        child: Text(
                          _firstChar(project.name),
                          maxLines: 1,
                          style: typography.labelLarge?.copyWith(
                            color: identity,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typography.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _StatusBadge(
                        earned: earned,
                        projectId: project.id,
                        basis: metrics.breakEvenBasis,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (showProgress) ...<Widget>[
                    LedgerProgressBar(
                      barKey: ValueKey<String>(
                        'project-progress-${project.id}',
                      ),
                      value: progress,
                      color: progressColor,
                      height: LedgerProgressBar.thick,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        // 两侧都给 Flexible：项目名可以长到 24 字，金额可以到
                        // ￥99,999,999.99，320 宽的屏上两个 Text 硬挤必然 overflow。
                        Flexible(
                          child: Text(
                            earned
                                ? '回本进度 100%'
                                : '回本进度 ${(progress * 100).toStringAsFixed(1)}%',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            earned
                                ? '纯利润 ￥${Money.formatCents(metrics.surplusCents)}'
                                : '还差 ￥${Money.formatCents(metrics.remainingToBreakEvenCents)}',
                            key: ValueKey<String>(
                              'project-gap-${project.id}',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: typography.bodySmall?.copyWith(
                              color: earned ? progressColor : scheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else ...<Widget>[
                    _DailyRow(projectId: project.id, metrics: metrics),
                  ],
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _Figure(
                          // 持续投入的项目里这笔钱只是回本线，
                          // 叫「初始投入」会让人以为开工当天付过一笔。
                          label: showProgress ? '初始投入' : '回本线',
                          cents: metrics.initialInvestmentCents,
                        ),
                      ),
                      Expanded(
                        child: _Figure(
                          label: '累计收入',
                          cents: metrics.incomeCents,
                          tone: MoneyTone.income,
                        ),
                      ),
                      Expanded(
                        child: _Figure(
                          label: '累计支出',
                          cents: metrics.expenseCents,
                          tone: MoneyTone.expense,
                        ),
                      ),
                      Expanded(
                        child: _Figure(
                          label: '净收益',
                          cents: metrics.netCents,
                          tone: MoneyTone.auto,
                        ),
                      ),
                    ],
                  ),
                  if (earned) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      'ROI ${(metrics.roi * 100).toStringAsFixed(1)}%（已回本）',
                      style: typography.bodySmall?.copyWith(
                        color: progressColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  // 预算与利润目标（指令 22 三②）：
                  // 两者都只在用户设过之后才出现 —— 没设预算的项目不该被一条
                  // 「0 / 0 已用 0%」占掉一行，那是噪音不是信息。
                  if (metrics.hasBudget) ...<Widget>[
                    const SizedBox(height: 10),
                    _BudgetRow(projectId: project.id, metrics: metrics),
                  ],
                  if (metrics.hasProfitTarget) ...<Widget>[
                    const SizedBox(height: 8),
                    _TargetRow(projectId: project.id, metrics: metrics),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 项目身份色：从 id 派生一个稳定色相。
///
/// 【为什么不用项目名】名字可以随时改，改完卡片换个颜色，用户会以为
/// 换了项目。id 建完就不动，颜色才跟得住。
///
/// 【为什么手写 FNV-1a 而不用 hashCode】String.hashCode 在 Dart 里不保证
/// 跨版本 / 跨平台稳定，同一份数据换台机器就可能变一个色。
///
/// 饱和度和亮度按主题分开给：深色底上要提亮（0.62），浅色底上要压沉
/// （0.42），否则同一个色相在两种主题里一个是荧光笔一个是脏灰。
Color _identityOf(BuildContext context, String id) {
  int hash = 0x811c9dc5;
  for (final int unit in id.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  return HSLColor.fromAHSL(
    1,
    (hash % 360).toDouble(),
    isDark ? 0.46 : 0.48,
    isDark ? 0.64 : 0.38,
  ).toColor();
}

/// 名字的第一个字。空名兜底成「项」，不让头像变成一个空格子。
String _firstChar(String name) {
  final String trimmed = name.trim();
  if (trimmed.isEmpty) return '项';
  return trimmed.characters.first;
}

/// 预算使用条：已用金额 / 预算金额 + 百分比。
///
/// 接近（≥80%）用琥珀色、超出用红色：预算这件事的价值全在「提前一点知道」，
/// 等到超了才变红，这条进度条就只是个事后通报。
class _BudgetRow extends StatelessWidget {
  const _BudgetRow({required this.projectId, required this.metrics});

  final String projectId;
  final ProjectMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    final Color color = metrics.isOverBudget
        ? scheme.error
        : (metrics.isNearBudget ? const Color(0xFFB45309) : scheme.primary);

    return Column(
      key: ValueKey<String>('project-budget-row-' + projectId),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              metrics.isOverBudget ? '超出预算' : '预算已用',
              style: typography.labelSmall?.copyWith(color: color),
            ),
            const Spacer(),
            Text(
              '￥' +
                  Money.formatCents(metrics.expenseCents) +
                  ' / ￥' +
                  Money.formatCents(metrics.budgetCents),
              key: ValueKey<String>('project-budget-text-' + projectId),
              style: typography.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LedgerProgressBar(
          barKey: ValueKey<String>('project-budget-bar-' + projectId),
          value: metrics.budgetUsage,
          color: color,
        ),
        if (metrics.isOverBudget) ...<Widget>[
          const SizedBox(height: 3),
          Text(
            '超了 ￥' +
                Money.formatCents(metrics.expenseCents - metrics.budgetCents),
            style: typography.labelSmall?.copyWith(color: scheme.error),
          ),
        ],
      ],
    );
  }
}

/// 利润目标进度：净收益 / 目标 + 百分比。
///
/// 与「回本进度」是两条独立的线：回本问「投的钱赚回来没有」，
/// 目标问「赚到我想赚的数没有」。混成一条会让两个数字互相污染。
class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.projectId, required this.metrics});

  final String projectId;
  final ProjectMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final bool reached = metrics.isProfitReached;
    final Color color = reached
        ? AppTheme.incomeColor(Theme.of(context).brightness)
        : scheme.primary;

    return Column(
      key: ValueKey<String>('project-target-row-' + projectId),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              reached ? '利润目标已达成' : '利润目标',
              style: typography.labelSmall?.copyWith(
                color: color,
                fontWeight: reached ? FontWeight.w600 : null,
              ),
            ),
            const Spacer(),
            Text(
              '￥' +
                  Money.formatCents(metrics.netCents) +
                  ' / ￥' +
                  Money.formatCents(metrics.profitTargetCents),
              key: ValueKey<String>('project-target-text-' + projectId),
              style: typography.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LedgerProgressBar(
          barKey: ValueKey<String>('project-target-bar-' + projectId),
          value: metrics.profitProgress,
          color: color,
        ),
        if (!reached) ...<Widget>[
          const SizedBox(height: 3),
          Text(
            '还差 ￥' + Money.formatCents(metrics.remainingToProfitTargetCents),
            style: typography.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.earned,
    required this.projectId,
    this.basis = BreakEvenBasis.fixed,
  });

  final bool earned;
  final String projectId;
  final BreakEvenBasis basis;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // 持续投入的项目不显示「已回本 / 进行中」：它的净收益每天都在变，
    // 一个跟着累计支出浮动的判定挂在列表上，今天绿明天灰，读起来像故障。
    // 改显示口径本身（持续投入 / 混合投入），那是稳定的属性。
    final bool showEarned = basis.showsProgress && earned;
    final Color color = showEarned
        ? AppTheme.incomeColor(Theme.of(context).brightness)
        : scheme.primary;
    return Container(
      key: ValueKey<String>('project-badge-$projectId'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            showEarned
                ? Icons.verified_rounded
                : (basis.showsProgress
                    ? Icons.trending_up_rounded
                    : Icons.autorenew_rounded),
            size: AppTheme.iconXs,
            color: color,
          ),
          const SizedBox(width: 3),
          Text(
            showEarned ? '已回本' : (basis.showsProgress ? '进行中' : basis.label),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

/// 持续投入口径下，列表卡里替代进度条的那一行：今日投入 / 今日收入 / 当日净额。
///
/// 为什么不画双柱图：卡片高度是固定的，14 个时间槽塞进 60px 里柱宽不到 2px，
/// 看上去像一排噪点。日维度图放在详情页，列表里只给三个能读的数。
class _DailyRow extends StatelessWidget {
  const _DailyRow({required this.projectId, required this.metrics});

  final String projectId;
  final ProjectMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int net = metrics.todayNetCents;

    return Row(
      key: ValueKey<String>('project-daily-row-$projectId'),
      children: <Widget>[
        _DailyCell(
          label: '今日投入',
          text: '￥${Money.formatCents(metrics.todayExpenseCents)}',
          color: metrics.todayExpenseCents > 0
              ? scheme.error
              : scheme.onSurfaceVariant,
          typography: typography,
        ),
        const SizedBox(width: 12),
        _DailyCell(
          label: '今日收入',
          text: '￥${Money.formatCents(metrics.todayIncomeCents)}',
          color: metrics.todayIncomeCents > 0
              ? AppTheme.incomeColor(Theme.of(context).brightness)
              : scheme.onSurfaceVariant,
          typography: typography,
        ),
        const Spacer(),
        Text(
          net == 0
              ? '今天还没有流水'
              : (net > 0
                  ? '今天赚了 ￥${Money.formatCents(net)}'
                  : '今天亏了 ￥${Money.formatCents(-net)}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typography.bodySmall?.copyWith(
            color: net == 0
                ? scheme.onSurfaceVariant
                : (net > 0
                    ? AppTheme.incomeColor(Theme.of(context).brightness)
                    : scheme.error),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _DailyCell extends StatelessWidget {
  const _DailyCell({
    required this.label,
    required this.text,
    required this.color,
    required this.typography,
  });

  final String label;
  final String text;
  final Color color;
  final TextTheme typography;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: typography.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typography.bodySmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.label,
    required this.cents,
    this.tone = MoneyTone.neutral,
  });

  final String label;
  final int cents;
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
        const SizedBox(height: 3),
        // 【V27 四格补币符】这一排是「初始投入 / 累计收入 / 累计支出 /
        // 净收益」四个并排的金额，以前全裸数字（300.00 / 860.00 / 0.00 /
        // 860.00），同一张卡里「纯利润 ￥560.00」「还差 ￥140.00」却带 ￥ ——
        // 同一屏两种写法，读起来像两类量。
        MoneyText(
          cents,
          tone: tone,
          symbol: true,
          style: typography.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
