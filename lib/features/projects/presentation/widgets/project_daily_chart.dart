import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/project_calculator.dart';

/// 项目日维度的「每日投入 vs 收入」双柱图。
///
/// 【为什么这个口径的项目不给回本进度条，而给这张图】
/// 持续投入的项目（每天进货、每天出摊）里，「累计支出」本身每天都在涨。
/// 拿净收益去比一个跟着涨的分母，进度条永远贴在 0 附近 ——
/// 用户看到的是「我干了半个月一点进展都没有」，而他实际上每天都在赚钱。
/// 这种项目真正要回答的问题是「今天这笔投进去，今天收回来了没有」，
/// 所以横轴是天，两根柱子分别是一天的投入和一天的收入。
///
/// 【为什么补零天】只画有记录的天，两根相隔一周的柱子会挨在一起，
/// 看上去像连着两天都在投。补上中间的空槽，间距才是真的。
class ProjectDailyChart extends StatefulWidget {
  const ProjectDailyChart({
    super.key,
    required this.points,
    this.height = 150,
    this.today,
  });

  final List<ProjectDailyPoint> points;
  final double height;

  /// 注入「今天」，测试里钉死日期用；正式运行走系统时钟。
  final DateTime? today;

  @override
  State<ProjectDailyChart> createState() => _ProjectDailyChartState();
}

class _ProjectDailyChartState extends State<ProjectDailyChart>
    with SingleTickerProviderStateMixin {
  /// 柱子的入场生长（A3）。420ms 有限帧，跑完停在 1.0 ——
  /// 截图脚本与 pumpAndSettle 都能收敛，不会有常驻动画在后台空转。
  late final AnimationController _grow;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // reduceMotion 读的是 MediaQuery，initState 里拿不到 —— 放到这里。
    // 只起一次：依赖变化（比如转屏）不该让柱子重新长一遍。
    if (_started) return;
    _started = true;
    // 走档位表：早先写死 420 与 motionChart 同值，但绕开了「减少动效」
    // 这一层 —— 用户明确要求少动的时候，柱子还是会长出来。
    _grow = AnimationController(
      vsync: this,
      duration: reduceInfoMotion(context) ? Duration.zero : AppTheme.motionGrow,
    );
    _grow.forward();
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<ProjectDailyPoint> points = widget.points;
    final double height = widget.height;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    final DateTime today = widget.today ?? DateTime.now();
    // 本地日零点：和 ProjectCalculator 生成 dayStartMs 的口径必须一致，
    // 用 UTC 或直接比较毫秒戳会让「今天」在时区边界上错一天。
    final int todayStartMs =
        DateTime(today.year, today.month, today.day).millisecondsSinceEpoch;

    final List<ProjectDailyPoint> active = points
        .where((ProjectDailyPoint p) => !p.isEmpty)
        .toList(growable: false);

    if (active.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.insights_rounded,
                size: AppTheme.iconLg,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 6),
              Text(
                '最近两周还没有流水',
                style: typography.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '记一笔，这里就能看出每天投入收回了多少',
                style: typography.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      );
    }

    int maxCents = 0;
    for (final ProjectDailyPoint p in points) {
      if (p.incomeCents > maxCents) maxCents = p.incomeCents;
      if (p.expenseCents > maxCents) maxCents = p.expenseCents;
    }
    final int axisMax = _niceCeiling(maxCents);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: height,
          child: AnimatedBuilder(
            animation: _grow,
            builder: (BuildContext context, Widget? _) => CustomPaint(
              key: const ValueKey<String>('project-daily-chart-canvas'),
              painter: _DailyPainter(
                points: points,
                axisMaxCents: axisMax,
                progress: _grow.value,
                todayStartMs: todayStartMs,
                todayColor: scheme.primary,
                incomeColor: AppTheme.incomeColor(Theme.of(context).brightness),
                expenseColor: scheme.error,
                gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
                // TextPainter 不挂 Widget 树，拿不到主题字体族；
                // 不从 textTheme 取一份带 fontFamily 的样式，中文会渲染成方框。
                labelStyle:
                    (typography.labelSmall ?? const TextStyle()).copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                ),
                textDirection: Directionality.of(context),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            _LegendDot(
              color: AppTheme.incomeColor(Theme.of(context).brightness),
              label: '收入',
            ),
            const SizedBox(width: 14),
            _LegendDot(color: scheme.error, label: '投入'),
          ],
        ),
      ],
    );
  }
}

/// 把上限抬到「好看的刻度」：1 / 2 / 5 × 10^n。
int _niceCeiling(int cents) {
  if (cents <= 0) return 100;
  int magnitude = 1;
  while (magnitude * 10 <= cents) {
    magnitude *= 10;
  }
  for (final int step in <int>[1, 2, 5, 10]) {
    final int candidate = magnitude * step;
    if (candidate >= cents) return candidate;
  }
  return magnitude * 10;
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: typography.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _DailyPainter extends CustomPainter {
  _DailyPainter({
    required this.points,
    required this.axisMaxCents,
    required this.incomeColor,
    required this.expenseColor,
    required this.gridColor,
    required this.labelStyle,
    required this.textDirection,
    this.progress = 1,
    this.todayStartMs = 0,
    this.todayColor = const Color(0xFF000000),
  });

  final List<ProjectDailyPoint> points;
  final int axisMaxCents;
  final Color incomeColor;
  final Color expenseColor;
  final Color gridColor;
  final TextStyle labelStyle;
  final TextDirection textDirection;

  /// 柱子生长进度 0→1（A3）。1 = 静止终态。
  final double progress;

  /// 今天那一槽的 dayStartMs；0 表示不标（测试或数据里没有今天）。
  final int todayStartMs;

  /// 今天标记的颜色（主色）。
  final Color todayColor;

  /// 底部留给日期标签的高度。
  static const double _axisHeight = 16;
  static const double _topPadding = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final double chartBottom = size.height - _axisHeight;
    final double chartHeight = chartBottom - _topPadding;
    if (chartHeight <= 0 || points.isEmpty) return;

    final Paint grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    // 基线：没有它，空天和有数据的天在视觉上分不开。
    canvas.drawLine(
      Offset(0, chartBottom),
      Offset(size.width, chartBottom),
      grid,
    );

    final double slot = size.width / points.length;
    // 两根柱 + 中间缝，总宽占槽宽的 62%，剩下的留给相邻两天。
    final double barWidth = (slot * 0.62 / 2).clamp(1.5, 9.0);
    final double gap = barWidth * 0.22;

    final Paint incomePaint = Paint()..color = incomeColor;
    final Paint expensePaint = Paint()..color = expenseColor;
    // 零值底线与今天标记（D3）。
    //
    // 【为什么零值也要画东西】补零天本来只是为了让间距是真的，
    // 但一整排空白会让用户以为「图没画完」或「那几天数据丢了」。
    // 一条 2px 的浅线明确表示「这天看过了，是 0」。
    final Paint zeroPaint = Paint()
      ..color = (labelStyle.color ?? gridColor).withValues(alpha: 0.25)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final Paint todayStroke = Paint()
      ..color = todayColor.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final Paint todayDot = Paint()..color = todayColor;
    final RRect clip = RRect.fromLTRBR(
      0,
      _topPadding,
      size.width,
      chartBottom,
      const Radius.circular(4),
    );
    canvas.save();
    canvas.clipRRect(clip);

    for (int i = 0; i < points.length; i++) {
      final ProjectDailyPoint point = points[i];
      final double centerX = slot * i + slot / 2;
      final double leftX = centerX - barWidth - gap / 2;
      final double rightX = centerX + gap / 2;

      _bar(
        canvas: canvas,
        paint: expensePaint,
        left: leftX,
        width: barWidth,
        bottom: chartBottom,
        chartHeight: chartHeight,
        cents: point.expenseCents,
        progress: progress,
      );
      _bar(
        canvas: canvas,
        paint: incomePaint,
        left: rightX,
        width: barWidth,
        bottom: chartBottom,
        chartHeight: chartHeight,
        cents: point.incomeCents,
        progress: progress,
      );

      if (point.isEmpty && progress > 0) {
        // 一天两根柱都没有数：画一条横跨两根柱位的底线，
        // 从 expense 左缘到 income 右缘，视觉上等于「这一天是空的」。
        canvas.drawLine(
          Offset(leftX, chartBottom - 1),
          Offset(rightX + barWidth, chartBottom - 1),
          zeroPaint,
        );
      }

      if (todayStartMs > 0 && point.dayStartMs == todayStartMs) {
        // 今天：整槽描边 + 柱底圆点。
        //
        // 【为什么不用「高亮填充」】今天可能一分钱没花，填充高亮会把
        // 空槽画成有数据的槽；描边表达的是「这一格是今天」，
        // 和「这一格有多少钱」是两件事。
        final double boxLeft = leftX - 1.5;
        final double boxRight = rightX + barWidth + 1.5;
        canvas.drawRRect(
          RRect.fromLTRBR(
            boxLeft,
            _topPadding,
            boxRight,
            chartBottom,
            const Radius.circular(3),
          ),
          todayStroke,
        );
        canvas.drawCircle(
          Offset((boxLeft + boxRight) / 2, chartBottom - 2),
          2,
          todayDot,
        );
      }
    }
    canvas.restore();

    // 日期标签：14 个槽全标会糊成一片，隔三个标一个。
    //
    // 从**最后一天往前**倒排，而不是从前往后按 i % 3 取：
    // 从前往后取的话，长度不是 3 的倍数时最后两个标签会挨在一起
    // （14 槽取到 12 号槽 + 必标的 13 号槽，两个标签直接叠成「11/281/29」）。
    // 倒排能保证「最后一天必标」且相邻标签至少隔 3 个槽。
    final List<int> labelIndexes = <int>[];
    for (int i = points.length - 1; i >= 0; i -= 3) {
      labelIndexes.add(i);
    }
    for (final int i in labelIndexes.reversed) {
      _label(
        canvas: canvas,
        text: points[i].label,
        centerX: slot * i + slot / 2,
        top: chartBottom + 3,
        maxWidth: slot * 3,
      );
    }
  }

  void _bar({
    required Canvas canvas,
    required Paint paint,
    required double left,
    required double width,
    required double bottom,
    required double chartHeight,
    required int cents,
    required double progress,
  }) {
    if (cents <= 0 || progress <= 0) return;
    final double ratio = (cents / axisMaxCents).clamp(0.0, 1.0);
    // 给个 2px 的地板：一天只花了 1 块钱也该看得见柱子，
    // 否则「今天投了但很少」和「今天没投」在图上一样是空白。
    // 入场阶段整根按进度缩放（柱宽不变），像从基线长上来。
    final double barHeight =
        (chartHeight * ratio).clamp(2.0, chartHeight) * progress;
    canvas.drawRRect(
      RRect.fromLTRBR(
        left,
        bottom - barHeight,
        left + width,
        bottom,
        const Radius.circular(2),
      ),
      paint,
    );
  }

  void _label({
    required Canvas canvas,
    required String text,
    required double centerX,
    required double top,
    required double maxWidth,
  }) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: textDirection,
    )..layout(maxWidth: maxWidth);
    painter.paint(canvas, Offset(centerX - painter.width / 2, top));
  }

  @override
  bool shouldRepaint(_DailyPainter old) {
    if (old.axisMaxCents != axisMaxCents) return true;
    if (old.progress != progress) return true;
    if (old.todayStartMs != todayStartMs) return true;
    if (old.todayColor != todayColor) return true;
    if (old.points.length != points.length) return true;
    for (int i = 0; i < points.length; i++) {
      if (old.points[i].incomeCents != points[i].incomeCents) return true;
      if (old.points[i].expenseCents != points[i].expenseCents) return true;
      if (old.points[i].dayStartMs != points[i].dayStartMs) return true;
    }
    return old.incomeColor != incomeColor ||
        old.expenseColor != expenseColor ||
        old.gridColor != gridColor ||
        old.labelStyle != labelStyle;
  }
}

/// 供卡片调用：把「今日投入 / 今日收入 / 当日净额 / 累计净额」排成两行。
///
/// 放在这里而不是卡片内部，是因为它是这套口径的**表达**本身 ——
/// 换掉进度条之后顶上来的就是这四个数字，逻辑和布局都归它管。
class ProjectDailySummary extends StatelessWidget {
  const ProjectDailySummary({super.key, required this.metrics});

  final ProjectMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: _DailyMetric(
                label: '今日投入',
                cents: metrics.todayExpenseCents,
                tone: MoneyTone.expense,
                keyName: 'project-today-expense',
              ),
            ),
            Expanded(
              child: _DailyMetric(
                label: '今日收入',
                cents: metrics.todayIncomeCents,
                tone: MoneyTone.income,
                keyName: 'project-today-income',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.4),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Text(
              '当日净额',
              style: typography.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _signed(metrics.todayNetCents),
              key: const ValueKey<String>('project-today-net'),
              style: typography.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: metrics.todayNetCents < 0
                    ? scheme.error
                    : AppTheme.incomeColor(Theme.of(context).brightness),
              ),
            ),
            const Spacer(),
            Text(
              '累计净额',
              style: typography.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _signed(metrics.netCents),
              key: const ValueKey<String>('project-cumulative-net'),
              style: typography.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: metrics.netCents < 0
                    ? scheme.error
                    : AppTheme.incomeColor(Theme.of(context).brightness),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 净额带正负号。不带号的话「今天赚了 50」和「今天亏了 50」
  /// 只差一个颜色，色弱用户读不出来。
  static String _signed(int cents) {
    final String body = Money.formatCents(cents.abs());
    return (cents < 0 ? '−￥' : '+￥') + body;
  }
}

class _DailyMetric extends StatelessWidget {
  const _DailyMetric({
    required this.label,
    required this.cents,
    required this.tone,
    required this.keyName,
  });

  final String label;
  final int cents;
  final MoneyTone tone;
  final String keyName;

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
