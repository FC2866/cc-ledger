import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/sheen_sweep.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/analytics.dart';

/// 一个月里每天的支出热力图（指令 22 四②·进阶可视化）。
///
/// **为什么是格子不是折线**：折线回答「走势」，格子回答「哪几天在花」。
/// 一个月只有 28~31 个点，折线会抖成一团刺，格子铺开一眼就能看出
/// 「周末花得凶」还是「月中一笔房租顶掉半个月」。
///
/// 排版固定 7 列（周一…周日）× 5~6 行，与日历对齐 ——
/// 用户脑子里的月份本来就是这个形状，换一种排法要重新学一遍。
class MonthHeatmap extends StatefulWidget {
  const MonthHeatmap({
    super.key,
    required this.year,
    required this.month,
    required this.points,
    this.today,
  });

  final int year;
  final int month;

  /// 该月逐日支出，长度必须等于当月天数（见 [Analytics.dailySpend]）。
  final List<DaySpendPoint> points;

  /// 注入「今天」，测试里钉死日期用；正式运行走系统时钟。
  final DateTime? today;

  /// 格子的列数：一周七天。
  static const int columns = 7;

  /// 格子之间的缝。格宽 = (可用宽 - 6 * 缝) / 7，格高跟格宽一致，
  /// 保证格子是正方形 —— 长条格会让「深浅」读成「大小」。
  static const double gap = 5;

  /// 颜色档位：0 = 没花钱 / 未来 / 不在本月，1~4 由浅到深。
  ///
  /// 阈值取当月「有花钱的那些天」的平均值，而不是固定金额：
  /// 记 500 块和记 5 万块的人，深浅该落在自己的尺度上。
  static int tierOf(int cents, int averageCents) {
    if (cents <= 0 || averageCents <= 0) return 0;
    if (cents * 2 <= averageCents) return 1;
    if (cents <= averageCents) return 2;
    if (cents <= averageCents * 2) return 3;
    return 4;
  }

  @override
  State<MonthHeatmap> createState() => _MonthHeatmapState();
}

class _MonthHeatmapState extends State<MonthHeatmap> {
  /// 当前点开的日期（当月第几天），null 表示没选。
  int? _selectedDay;

  static const List<String> _weekdayLabels = <String>[
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];

  @override
  void didUpdateWidget(MonthHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 翻月之后旧的选中日没有意义，留着会让标题写着「3 日」而格子已经换了一张脸。
    if (oldWidget.year != widget.year || oldWidget.month != widget.month) {
      _selectedDay = null;
    }
  }

  int get _averageCents {
    var total = 0;
    var days = 0;
    for (final DaySpendPoint p in widget.points) {
      if (p.expenseCents <= 0) continue;
      total += p.expenseCents;
      days += 1;
    }
    if (days == 0) return 0;
    // 向上取整：平均 1 分钱也要给出一个非 0 的分母，否则整张图全是最浅档。
    return (total + days - 1) ~/ days;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<DaySpendPoint> points = widget.points;

    if (points.isEmpty) {
      return const SizedBox.shrink();
    }

    final DateTime today = widget.today ?? DateTime.now();
    final bool isCurrentMonth =
        today.year == widget.year && today.month == widget.month;
    // DateTime.weekday：周一 1 … 周日 7；减 1 得到本月 1 号之前要空几格。
    final int leading = DateTime(widget.year, widget.month, 1).weekday - 1;
    final int totalCells =
        ((leading + points.length) / MonthHeatmap.columns).ceil() *
            MonthHeatmap.columns;
    final int average = _averageCents;

    return Container(
      key: const ValueKey<String>('month-heatmap'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _caption(theme),
          const SizedBox(height: 8),
          _weekdayHeader(theme),
          const SizedBox(height: 5),
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double cell =
                  (constraints.maxWidth - MonthHeatmap.gap * 6) / 7;
              return Column(
                children: <Widget>[
                  for (var row = 0; row < totalCells ~/ 7; row++)
                    Padding(
                      padding: EdgeInsets.only(
                        top: row == 0 ? 0 : MonthHeatmap.gap,
                      ),
                      child: Row(
                        children: <Widget>[
                          for (var col = 0; col < 7; col++)
                            Padding(
                              padding: EdgeInsets.only(
                                left: col == 0 ? 0 : MonthHeatmap.gap,
                              ),
                              child: _cell(
                                theme,
                                row * 7 + col - leading + 1,
                                cell,
                                isCurrentMonth: isCurrentMonth,
                                todayDay: today.day,
                                average: average,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// 标题行：没选时是一句提示，选了就报当天的数。
  ///
  /// 高度固定 20，否则点击时整张图会往下跳一格。
  Widget _caption(ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle? base = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final int? day = _selectedDay;

    if (day == null) {
      return SizedBox(
        height: 20,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '点一格看当天花了多少',
            key: const ValueKey<String>('heatmap-caption'),
            style: base,
          ),
        ),
      );
    }

    final DaySpendPoint point = widget.points[day - 1];
    return SizedBox(
      height: 20,
      child: Row(
        key: const ValueKey<String>('heatmap-caption'),
        children: <Widget>[
          Text(
            '$day 日',
            style: base?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          MoneyText(
            point.expenseCents,
            tone: MoneyTone.expense,
            fitted: false,
            style: base?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            point.count == 0 ? '没有支出' : '${point.count} 笔',
            style: base,
          ),
        ],
      ),
    );
  }

  Widget _weekdayHeader(ThemeData theme) {
    final TextStyle? style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
    );
    return Row(
      children: <Widget>[
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(child: Text(_weekdayLabels[i], style: style)),
          ),
      ],
    );
  }

  /// 一格。day 落在 1..月末之外就是空格（月初之前 / 月末之后的占位）。
  Widget _cell(
    ThemeData theme,
    int day,
    double size, {
    required bool isCurrentMonth,
    required int todayDay,
    required int average,
  }) {
    final ColorScheme scheme = theme.colorScheme;
    final bool inMonth = day >= 1 && day <= widget.points.length;
    final bool future = isCurrentMonth && day > todayDay;

    if (!inMonth) {
      return SizedBox(width: size, height: size);
    }

    final DaySpendPoint point = widget.points[day - 1];
    final int tier =
        future ? 0 : MonthHeatmap.tierOf(point.expenseCents, average);
    // 四档的透明度分深色/浅色两套，不能共用一组数。
    // 主色 #A8C7FA 叠在深色底 #0F1115 上，α0.10 只剩一格几乎看不见的灰蓝，
    // 和「没花钱」那一档混成一片；浅色反过来，α 一高就糊成实心块。
    final bool dark = theme.brightness == Brightness.dark;
    final Color fill = switch (tier) {
      // 「没花钱」那一档：槽压在 inset 底上，深色取亮一阶、浅色取暗一阶，
      // 直接读 insetFill 自己处理方向，别再手写一组 alpha。
      0 => AppTheme.insetFill(scheme, darkAlpha: dark ? 0.55 : 0.4),
      1 => scheme.primary.withValues(alpha: dark ? 0.16 : 0.10),
      2 => scheme.primary.withValues(alpha: dark ? 0.34 : 0.28),
      3 => scheme.primary.withValues(alpha: dark ? 0.56 : 0.50),
      _ => scheme.primary.withValues(alpha: dark ? 0.82 : 0.75),
    };
    final bool selected = _selectedDay == day;
    // 【V26 / V-3 今天在呼吸】热力图 42 格里，「今天」是唯一一个
    // 用户会反复对照的位置（「今天花了多少」），但它混在同色阶里
    // 一眼找不到。给它一圈 2.4s 的呼吸描边：不改变格子的底色——
    // 底色是数据，不能被动画改；只加一层会呼吸的线。
    //
    // 选中时关掉：选中态自己有一条固定的强调边，两条叠加会变成
    // 一粗一细两层框，读起来像没对齐。
    final bool isToday = isCurrentMonth && day == todayDay;

    Widget box = AnimatedContainer(
      duration: motionDuration(context, AppTheme.motionFast),
      curve: AppTheme.motionCurve,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        // 选中边固定 1：1.5 的边在 6 半径的小格子上会把圆角吃掉。
        // 常驻一条透明边 —— null → 1 的切换会让格子跟着缩一下。
        border: Border.all(
          color: selected
              ? scheme.primary.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.9 : 0.8,
                )
              : Colors.transparent,
        ),
      ),
    );

    if (isToday && !selected) {
      box = PulseGlow(
        key: const ValueKey<String>('heatmap-today-pulse'),
        color: scheme.primary,
        minAlpha: dark ? 0.28 : 0.22,
        maxAlpha: dark ? 0.62 : 0.5,
        child: box,
      );
    }

    // 未来的日子点了也没有数据，不给它一个按下去会动的手感。
    if (future) {
      return SizedBox(width: size, height: size, child: box);
    }

    return SizedBox(
      width: size,
      height: size,
      child: GestureDetector(
        key: ValueKey<String>('heatmap-cell-$day'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(
          () => _selectedDay = selected ? null : day,
        ),
        child: box,
      ),
    );
  }
}
