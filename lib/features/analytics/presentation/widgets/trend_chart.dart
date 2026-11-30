import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/analytics.dart';
// 画法枚举住在域层（provider 也要用），这里直接用它的名字。
import '../../domain/analytics_chart_style.dart';

/// 月度收支趋势图（指令 22 四①）。
///
/// 【为什么手写 CustomPainter 而不引图表库】
/// 项目至今零图表依赖，为一张六列柱状图引 fl_chart（含其动画/触摸/主题
/// 全套）会把包体积和升级风险一起带进来。这里只需要「六组双柱 + 月份轴 +
/// 一条零线」，两百行画完，深浅主题跟着 ColorScheme 走。
///
/// 【柱 / 线两档（V20）】原先这里写死双柱，理由是「折线在两点之间连出来
/// 的斜线没有含义」—— 这句话只在**只有两个月**时成立：两点之间除了那条
/// 直线没有别的可能，斜率是被连线规则捏出来的。可看 6 个月或整年时，
/// 相邻两月的落差是真实发生的，斜率恰好是「变化有多快」的读数，柱图反而
/// 要读者自己比高度。所以改成可选，默认仍是柱（多数人第一次来只有两三个
/// 月的数据），点数不足 [TrendChart.minPointsForLine] 时连线那档置灰 ——
/// 不是藏起来：藏起来用户不知道有这个东西，置灰才能说明「还不够画」。
///
/// 【点选（D1）】点一根柱 → 该月高亮、柱顶浮出数值气泡、其余月份降透明度；
/// 给了 [onMonthTap] 的话同时把复盘页切到那个月，图和下面的对比卡、
/// 排行、逐月对比一起变 —— 一张静态图变成可以查的面板。
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.points,
    this.height = 176,
    this.selectedMonth,
    this.onMonthTap,
    this.style = AnalyticsChartStyle.bar,
    this.onStyleChange,
  });

  /// 少于这么多点就不给连线。
  ///
  /// 3 是能画出「一个转折」的最少点数：两点只能连一条直线，斜率完全由
  /// 两端决定，读者会把「连线规则」误当成「趋势」。
  static const int minPointsForLine = 3;

  final List<MonthPoint> points;
  final double height;

  /// 初始画法。默认柱。
  final AnalyticsChartStyle style;

  /// 切换画法时回调。传 null 则完全不显示那组胶囊（首页迷你图之类）。
  final ValueChanged<AnalyticsChartStyle>? onStyleChange;

  /// 外部选中的月份（1-12）。给了就以它为准，配合 [onMonthTap] 做受控组件。
  final int? selectedMonth;

  /// 点某一根柱时回调。为 null 时图表只自己高亮，不联动外部。
  ///
  /// 取消选中（再点同一根）回调的是 `null` —— 外部据此把月份退回默认值，
  /// 否则图上的高亮没了、下半页还停在那个月，两边说的不是同一件事。
  final ValueChanged<MonthPoint?>? onMonthTap;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> with TickerProviderStateMixin {
  /// 自己记一份选中态：外部没给 selectedMonth 时它就是唯一真相。
  int? _innerSelected;

  /// 自己记一份画法。有了 [TrendChart.onStyleChange] 就由外部接管，
  /// 否则点胶囊只改这里 —— 和选中态同一套「受控 / 非受控」约定，
  /// 免得一个组件两套状态规则。
  AnalyticsChartStyle? _innerStyle;

  AnalyticsChartStyle get _style {
    // _innerStyle 为 null = 「跟着外部传进来的走」，和选中态同一个约定。
    final AnalyticsChartStyle wanted = _innerStyle ?? widget.style;
    // 点不够时一律退回柱：宁可画得保守，也不画一条只有两点的「趋势」。
    return wanted == AnalyticsChartStyle.line && !_lineEnabled
        ? AnalyticsChartStyle.bar
        : wanted;
  }

  /// 连线那档能不能点。点不够时置灰而不是隐藏。
  bool get _lineEnabled => widget.points.length >= TrendChart.minPointsForLine;

  /// 柱子的入场生长（A3）。
  ///
  /// 【为什么不用 TweenAnimationBuilder 包住 CustomPaint】
  /// 每帧都会重建 painter 与整棵子树；这里只需要把 0→1 的进度喂给画笔，
  /// 用 controller 直接 setState 最小。重点是**有限帧**：420ms 后 controller
  /// 停在 1.0，不会继续调度，pumpAndSettle 与截图脚本都能收敛。
  late final AnimationController _grow;

  /// 标签比柱子晚一点淡入，先立柱子再落字。
  late final Animation<double> _labelFade;

  /// 柱顶光点（V26 / V-8）。
  ///
  /// 【为什么单独一个 controller】光点要在柱子长完的那一下才亮，比 [_grow]
  /// 晚 60ms；挂在同一个 controller 上就得改 [_labelFade] 那条 Interval，
  /// 而那条是给月份标签用的。两件事、两个节拍，各管一条。
  ///
  /// 时长写成 `motionChart + 60ms` 而不是用 Timer 延迟启动：多出的那 60ms
  /// 在曲线里空转，省掉一个在 dispose 时必须记得取消的定时器 —— 图被
  /// 滑出屏幕时 Timer 还在跑，是最难查的那类泄漏。
  late final AnimationController _spark;

  int? get _selected => widget.selectedMonth ?? _innerSelected;

  @override
  void initState() {
    super.initState();
    _grow = AnimationController(
      vsync: this,
      // 结构性变化（换月导致窗口滑动）走 AppTheme 的图表档，
      // 与日维度图同一个节奏；时长不在这里写死。
      duration: AppTheme.motionChart,
    );
    _labelFade = CurvedAnimation(
      parent: _grow,
      curve: const Interval(0.55, 1, curve: AppTheme.motionCurve),
    );
    _spark = AnimationController(
      vsync: this,
      duration: AppTheme.motionChart + const Duration(milliseconds: 60),
    );
    // 首帧就是 0 → 从零长上来；数据为空时不启动，免得空态也跑一遍动画。
    if (widget.points.isNotEmpty) {
      _grow.forward();
      _spark.forward();
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    _spark.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部换了月份（翻月箭头）就把内部那份丢掉，避免两套状态打架。
    if (widget.selectedMonth != oldWidget.selectedMonth) {
      _innerSelected = null;
    }
    // 外部主动改了画法（比如切整页口径时把线退回柱），以外部为准。
    if (widget.style != oldWidget.style) {
      _innerStyle = null;
    }
    // 点数变了（翻月导致窗口滑动）才重放生长；只是高亮变化不重放，
    // 否则每点一根柱整张图都要重新长一遍。
    if (widget.points.length != oldWidget.points.length &&
        widget.points.isNotEmpty) {
      _grow.forward(from: 0);
      _spark.forward(from: 0);
    }
  }

  /// 把点击的横坐标换算成第几个月；落在图外返回 null。
  void _handleTap(Offset localPosition, double width) {
    if (widget.points.isEmpty) return;
    final double slot = width / widget.points.length;
    final int index = (localPosition.dx / slot).floor();
    if (index < 0 || index >= widget.points.length) return;
    final MonthPoint point = widget.points[index];
    // 再点同一根 = 取消选中：留一条退路，否则气泡会一直挡着最高的那根柱。
    // 取消时也要通知外部（传 null），让下半页跟着退回默认月份 ——
    // 只清自己的高亮会让图和联动区块指向两个不同的月份。
    final bool same = _selected == point.month;
    setState(() => _innerSelected = same ? null : point.month);
    widget.onMonthTap?.call(same ? null : point);
  }

  /// 切画法。点不动时什么都不做（胶囊那边已经置灰）。
  void _selectStyle(AnalyticsChartStyle next) {
    if (next == _style) return;
    if (next == AnalyticsChartStyle.line && !_lineEnabled) return;
    // 换画法时把生长动画重跑一遍：柱子是「从下往上长」，折线是
    // 「从左往右描」，硬换会看到形状瞬间跳过去。
    // 不用 AnimatedSwitcher —— 它默认横向滑动，看起来像换了一张卡片，
    // 而这里换的只是同一份数据的画法。
    _grow.forward(from: 0);
    // 换回柱档时柱顶也要重新亮一次：这是同一次「重画」的一部分。
    if (next == AnalyticsChartStyle.bar) _spark.forward(from: 0);
    setState(() => _innerStyle = next);
    widget.onStyleChange?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    if (widget.points.isEmpty) {
      // 图表空态不能是一行灰字：一块 176px 高的空框里漂着「还没有足够的数据」，
      // 看起来像图没加载出来。给一个柱状图标 + 一句解释，读者就知道这是「还没
      // 攒够两个月」而不是「坏了」。
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.bar_chart_rounded,
                size: AppTheme.iconLg,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 6),
              Text(
                '还没有足够的数据',
                style: typography.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '记满一个月就有对比了',
                style: typography.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 纵轴上限：取收入/支出两侧最大值，向上取整到「好看的刻度」，
    // 免得最高那根柱子顶到边框、又没有一点余量。
    int maxCents = 0;
    for (final MonthPoint p in widget.points) {
      if (p.incomeCents > maxCents) maxCents = p.incomeCents;
      if (p.expenseCents > maxCents) maxCents = p.expenseCents;
    }
    final int axisMax = _niceCeiling(maxCents);
    final MonthPoint? selected = _selectedPoint();
    // 静止判定：只看减弱动效，柱顶光点直接给终态（不画）。
    // 「减弱透明效果」是玻璃材质开关，与动效无关。
    // 生长动画 _grow 是从 V19 就在的，也一并停在终态 —— 同一条规则。
    final bool still = reduceInfoMotion(context);

    return Column(
      children: <Widget>[
        // 【读数从浮层改到画布上方一行（V24）】原先是 132×70 的气泡压在
        // 选中那根柱顶上，柱子一高就只能夹回 y=0 —— 图上最高的两根正好
        // 被它整块盖住。看图本来就是看高度，最想看的被挡住，本末倒置。
        // 改成定高读数行：数字永远在同一个位置，不挡任何一根柱，也不随
        // 柱子高低上下跳。
        _TrendReadout(point: selected),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double width = constraints.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (TapUpDetails details) =>
                    _handleTap(details.localPosition, width),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Positioned.fill(
                      // 只让 CustomPaint 跟着动画重建：读数行、图例都是
                      // 静态的，没必要每帧重排一遍。
                      child: AnimatedBuilder(
                        // 两条 controller 合一个 listenable：柱子长、光点闪
                        // 是两个节拍，但画的是同一块画布，重建一次就够。
                        animation: still
                            ? _grow
                            : Listenable.merge(<Listenable>[
                                _grow,
                                _spark,
                              ]),
                        builder: (BuildContext context, Widget? _) =>
                            CustomPaint(
                          key: const ValueKey<String>('trend-chart-canvas'),
                          painter: _TrendPainter(
                            points: widget.points,
                            axisMaxCents: axisMax,
                            selectedMonth: selected?.month,
                            incomeColor: AppTheme.incomeColor(
                                Theme.of(context).brightness),
                            expenseColor: scheme.error,
                            gridColor:
                                scheme.outlineVariant.withValues(alpha: 0.45),
                            labelColor: scheme.onSurfaceVariant,
                            // 【为什么把 TextStyle 从主题里取出来传进去】
                            // 月份标签是 TextPainter 画的，TextPainter 不挂在 Widget
                            // 树上，拿不到 Theme 的 fontFamily —— 原来这里只写了
                            // color/fontSize，字体族落回平台默认，中文设备上直接渲染
                            // 成方框（截图里 2025 年 7~12 月全是 □）。从 textTheme 取
                            // 一份带字体族的基准样式传下去，主题换字体时图表也跟着换。
                            labelStyle:
                                (typography.labelSmall ?? const TextStyle())
                                    .copyWith(
                              color: scheme.onSurfaceVariant,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                            textDirection: Directionality.of(context),
                            progress: still ? 1 : _grow.value,
                            labelFade: still ? 1 : _labelFade.value,
                            spark: still ? 1 : _spark.value,
                            sparkColor: scheme.primary,
                            style: _style,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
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
            _LegendDot(color: scheme.error, label: '支出'),
            if (widget.onStyleChange != null) ...<Widget>[
              const SizedBox(width: 14),
              // 【画法胶囊（V20）】放图例这一行而不是另起一行：
              // 它们和「收入 / 支出」一样，说的是「这张图怎么读」，
              // 不是「看哪一段时期」—— 后者归页头那个月份步进器管。
              _StyleToggle(
                current: _style,
                lineEnabled: _lineEnabled,
                onSelect: _selectStyle,
              ),
            ],
          ],
        ),
      ],
    );
  }

  MonthPoint? _selectedPoint() {
    final int? month = _selected;
    if (month == null) return null;
    for (final MonthPoint p in widget.points) {
      if (p.month == month) return p;
    }
    return null;
  }

  /// 把上限抬到 1/2/5 × 10^n 的整数刻度，纵轴标签才好写成「1.5k」。
  static int _niceCeiling(int cents) {
    if (cents <= 0) return 100;
    final double yuan = cents / 100;
    double step = 1;
    while (step * 10 < yuan) {
      step *= 10;
    }
    // 现在 step <= yuan < step*10，往上找 1/2/5/10 倍的第一个超过 yuan 的。
    for (final double factor in <double>[1, 2, 5, 10]) {
      final double candidate = step * factor;
      if (candidate >= yuan) {
        return (candidate * 100).round();
      }
    }
    return (yuan * 100).round();
  }
}

/// 画布上方的读数行：选中月份的支出 / 收入，以及「看的是哪个月」。
///
/// 【为什么固定占两行高】它出现在图上方，高度一变整张图就会往下顶一下，
/// 点柱的时候手指底下的柱子跟着跳，非常难受。所以没选中时也用同高的
/// 那行提示顶住，只是内容换成「点任意一根柱看当月明细」。
class _TrendReadout extends StatelessWidget {
  const _TrendReadout({required this.point});

  /// 选中的那个月；null 表示当前没有高亮。
  final MonthPoint? point;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final MonthPoint? p = point;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: AppTheme.insetDecoration(scheme, radius: 10),
      child: AnimatedSwitcher(
        duration: AppTheme.motionFast,
        switchInCurve: AppTheme.motionCurve,
        switchOutCurve: AppTheme.motionCurve,
        child: p == null
            ? Row(
                key: const ValueKey<String>('trend-readout-idle'),
                children: <Widget>[
                  Icon(
                    Icons.touch_app_outlined,
                    size: 13,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '点任意一根柱看当月明细',
                      style: typography.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                key: const ValueKey<String>('trend-bubble'),
                children: <Widget>[
                  Text(
                    p.label,
                    style: typography.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 10),
                  _ReadoutValue(
                    label: '支出',
                    cents: p.expenseCents,
                    color: scheme.error,
                    style: typography.labelSmall,
                  ),
                  const SizedBox(width: 12),
                  _ReadoutValue(
                    label: '收入',
                    cents: p.incomeCents,
                    color: AppTheme.incomeColor(Theme.of(context).brightness),
                    style: typography.labelSmall,
                  ),
                ],
              ),
      ),
    );
  }
}

/// 「支出 1,174.00」这样的一格：色点 + 名称 + 金额。
class _ReadoutValue extends StatelessWidget {
  const _ReadoutValue({
    required this.label,
    required this.cents,
    required this.color,
    required this.style,
  });

  final String label;
  final int cents;
  final Color color;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: style?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 5),
        // 金额用 Flexible 收住：六位数加千分位在 320 窄屏上会顶出去。
        Flexible(
          child: MoneyText(
            cents,
            style: style?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
            symbol: false,
          ),
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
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
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

/// 柱 / 线 两档胶囊。
///
/// 和页头那组「月 / 年」一样是胶囊，但尺寸小一档：它控制的是这张图的画法，
/// 不是整页的口径，视觉重量不该压过页头。
class _StyleToggle extends StatelessWidget {
  const _StyleToggle({
    required this.current,
    required this.lineEnabled,
    required this.onSelect,
  });

  final AnalyticsChartStyle current;

  /// 连线能不能点。点不够时置灰 —— 藏起来用户不知道有这个东西，
  /// 置灰才能说明「还不够画」，也解释了为什么一直是柱。
  final bool lineEnabled;

  final ValueChanged<AnalyticsChartStyle> onSelect;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: AppTheme.insetDecoration(scheme, radius: AppTheme.radiusPill),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final AnalyticsChartStyle style in AnalyticsChartStyle.values)
            _StyleChip(
              style: style,
              selected: style == current,
              enabled: style != AnalyticsChartStyle.line || lineEnabled,
              scheme: scheme,
              onSelect: onSelect,
            ),
        ],
      ),
    );
  }
}

class _StyleChip extends StatelessWidget {
  const _StyleChip({
    required this.style,
    required this.selected,
    required this.enabled,
    required this.scheme,
    required this.onSelect,
  });

  final AnalyticsChartStyle style;
  final bool selected;
  final bool enabled;
  final ColorScheme scheme;
  final ValueChanged<AnalyticsChartStyle> onSelect;

  @override
  Widget build(BuildContext context) {
    final TextStyle? style_ = Theme.of(context).textTheme.labelSmall?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected
              ? AppTheme.chipSelectedInk(scheme)
              : (enabled
                  ? scheme.onSurfaceVariant
                  : scheme.onSurfaceVariant.withValues(alpha: 0.35)),
        );
    return SizedBox(
      height: 18,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        child: InkWell(
          key: ValueKey<String>('trend-style-' + style.value),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          onTap: enabled ? () => onSelect(style) : null,
          child: AnimatedContainer(
            duration: AppTheme.motionFast,
            curve: AppTheme.motionCurve,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? AppTheme.chipSelectedFill(scheme)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
            child: Text(style.label, style: style_),
          ),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.points,
    required this.axisMaxCents,
    required this.incomeColor,
    required this.expenseColor,
    required this.gridColor,
    required this.labelColor,
    required this.labelStyle,
    required this.textDirection,
    this.selectedMonth,
    this.progress = 1,
    this.labelFade = 1,
    this.spark = 1,
    required this.sparkColor,
    this.style = AnalyticsChartStyle.bar,
  });

  final List<MonthPoint> points;
  final int axisMaxCents;

  /// 画法。柱与线共用同一条零线、同一套网格与月份标签，
  /// 所以只在这一层分支，Widget 层不必维护两棵树。
  final AnalyticsChartStyle style;
  final Color incomeColor;
  final Color expenseColor;
  final Color gridColor;
  final Color labelColor;

  /// 带字体族的标签样式（见 TrendChart.build 里的说明）。
  final TextStyle labelStyle;
  final TextDirection textDirection;

  /// 选中的月份；其余月份降透明度退到后面。
  final int? selectedMonth;

  /// 柱子生长进度 0→1（A3 入场动效）。1 = 静止终态。
  final double progress;

  /// 月份标签的淡入进度 0→1，比柱子晚半拍。
  final double labelFade;

  /// 柱顶光点的总进度 0→1（V26 / V-8）。
  ///
  /// 和 [progress] 一起喂进来但**节拍不同**：柱子 420ms 长完，光点再多走
  /// 60ms 才亮。默认 1 表示「已经演完了」—— 静态重绘（截图、测试直接
  /// 构造 painter）不该凭空多出一颗点。
  final double spark;

  /// 光点颜色。用 primary 而不是收入绿：它说的是「这一年在这儿」，
  /// 不承载金额语义。
  final Color sparkColor;

  /// 光点在总进度上的有效区间起点（60 / 480）。
  static const double sparkDelay = 60 / 480;

  /// 底部留给月份标签的高度。
  static const double labelBand = 18;

  @override
  void paint(Canvas canvas, Size size) {
    final double plotHeight = size.height - labelBand;
    if (plotHeight <= 0 || points.isEmpty) return;

    final Paint grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    // 三条参考线：顶 / 中 / 底。底线上方是 0，画得实一点当坐标轴。
    for (final double ratio in <double>[0, 0.5, 1]) {
      final double y = plotHeight * ratio;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        ratio == 1
            ? (Paint()
              ..color = gridColor
              ..strokeWidth = 1.2)
            : grid,
      );
    }

    final double slot = size.width / points.length;

    if (style == AnalyticsChartStyle.line) {
      _paintLines(canvas, size, slot, plotHeight);
      _paintMonthLabels(canvas, size, slot, plotHeight);
      return;
    }

    // 一组双柱占 slot 的 56%，中间留 2px 缝；柱子再宽就贴在一起了。
    final double groupWidth = slot * 0.56;
    final double barWidth = (groupWidth - 2) / 2;

    for (int i = 0; i < points.length; i++) {
      final MonthPoint point = points[i];
      final double centerX = slot * i + slot / 2;
      final double left = centerX - groupWidth / 2;
      // 有选中时，未选中的月份压到 35% —— 它们还在，只是退到背景里。
      final bool dim = selectedMonth != null && selectedMonth != point.month;

      _bar(
        canvas,
        left: left,
        width: barWidth,
        cents: point.incomeCents,
        color: incomeColor,
        plotHeight: plotHeight,
        dim: dim,
        progress: progress,
      );
      _bar(
        canvas,
        left: left + barWidth + 2,
        width: barWidth,
        cents: point.expenseCents,
        color: expenseColor,
        plotHeight: plotHeight,
        dim: dim,
        progress: progress,
      );
    }

    _paintMonthLabels(canvas, size, slot, plotHeight);
    _paintSpark(canvas, slot, plotHeight);
  }

  /// 最高那根柱顶端闪的一颗光点（V26 / V-8）。
  ///
  /// 【为什么只闪两次就消失】常驻的亮点会被读成「这根柱子特别」—— 而它
  /// 只是最高的那根，最高的含义已经由高度说完了。两次闪光收在柱子长完的
  /// 那半秒里，是一次「图长出来了」的标点，不是一个持续的状态。
  ///
  /// 【为什么不画在 Widget 层】光点的位置依赖 axisMax 与 plotHeight，那是
  /// 画笔才知道的东西；放到 Widget 层就得把同一套换算再写一遍，两处迟早
  /// 对不上。
  void _paintSpark(Canvas canvas, double slot, double plotHeight) {
    if (style != AnalyticsChartStyle.bar) return;
    if (spark <= sparkDelay || spark >= 1) return;

    // 最高那根柱：收入与支出一起比，取最大的那一格。
    int bestIndex = -1;
    int bestCents = 0;
    double bestCenterX = 0;
    final double groupWidth = slot * 0.56;
    final double barWidth = (groupWidth - 2) / 2;
    for (int i = 0; i < points.length; i++) {
      final MonthPoint point = points[i];
      final double centerX = slot * i + slot / 2;
      final double left = centerX - groupWidth / 2;
      if (point.incomeCents > bestCents) {
        bestCents = point.incomeCents;
        bestIndex = i;
        bestCenterX = left + barWidth / 2;
      }
      if (point.expenseCents > bestCents) {
        bestCents = point.expenseCents;
        bestIndex = i;
        bestCenterX = left + barWidth + 2 + barWidth / 2;
      }
    }
    if (bestIndex < 0 || bestCents <= 0) return;

    final double t = ((spark - sparkDelay) / (1 - sparkDelay)).clamp(0.0, 1.0);
    // 两次闪：cos 走两整圈，前两下亮、最后落回暗，再乘一个整体淡出。
    final double pulse = 0.5 - 0.5 * math.cos(t * 2 * math.pi * 2);
    final double alpha = 0.5 * pulse * (1 - t);
    if (alpha <= 0.01) return;

    final double ratio = (bestCents / axisMaxCents).clamp(0.0, 1.0);
    final double y = plotHeight - plotHeight * ratio;
    final Offset center = Offset(bestCenterX, y);
    canvas.drawCircle(
      center,
      5,
      Paint()..color = sparkColor.withValues(alpha: alpha * 0.5),
    );
    canvas.drawCircle(
      center,
      2.2,
      Paint()..color = sparkColor.withValues(alpha: alpha),
    );
  }

  /// 柱与线共用的月份标签。挪出来是因为两种画法的标签规则完全一样，
  /// 各写一遍迟早会有一边忘了同步淡入进度。
  void _paintMonthLabels(
    Canvas canvas,
    Size size,
    double slot,
    double plotHeight,
  ) {
    for (int i = 0; i < points.length; i++) {
      final MonthPoint point = points[i];
      final double centerX = slot * i + slot / 2;
      final bool dim = selectedMonth != null && selectedMonth != point.month;
      _text(
        canvas,
        point.label,
        centerX,
        plotHeight + 4,
        size.width,
        fontSize: 10,
        color: (selectedMonth == point.month
                ? labelColor
                : labelColor.withValues(alpha: dim ? 0.4 : 1))
            .withValues(alpha: labelFade),
      );
    }
  }

  /// 折线：收入与支出各一条独立折线，各自连自己的点。
  ///
  /// 【为什么是两条而不是一条净值线】净值把一进一出抵成一笔，看起来更
  /// 「干净」，但收入 8000 / 支出 7900 与收入 100 / 支出 0 会是同一条线——
  /// 两种完全不同的月份画成同一张图，那是撒谎。两条线各自有含义，
  /// 交叉与张口本身就说明问题。
  ///
  /// 【为什么线下方铺一层很淡的同色】线是 2px，两点相距 40px 时它像根针；
  /// 底下铺到零线的 8% 渐变能让人看出「这块面积」，又不至于变成堆叠面积图
  /// （那会读成「累计」）。
  void _paintLines(Canvas canvas, Size size, double slot, double plotHeight) {
    _line(canvas, size, slot, plotHeight, incomeColor,
        (MonthPoint p) => p.incomeCents);
    _line(canvas, size, slot, plotHeight, expenseColor,
        (MonthPoint p) => p.expenseCents);
  }

  void _line(
    Canvas canvas,
    Size size,
    double slot,
    double plotHeight,
    Color color,
    int Function(MonthPoint) valueOf,
  ) {
    if (progress <= 0) return;

    final List<Offset> dots = <Offset>[];
    for (int i = 0; i < points.length; i++) {
      final double centerX = slot * i + slot / 2;
      final double ratio = (valueOf(points[i]) / axisMaxCents).clamp(0.0, 1.0);
      dots.add(Offset(centerX, plotHeight - plotHeight * ratio));
    }

    // 描线进度：线从左往右「描」出来，和柱子的「长出来」同源。
    // 只截取前 progress 段，不做透明度渐入 —— 半透明的线在浅色下看不清。
    final int last = ((dots.length - 1) * progress).floor();
    final List<Offset> drawn = <Offset>[];
    for (int i = 0; i <= last; i++) {
      drawn.add(dots[i]);
    }
    if (last >= 0 && last < dots.length - 1 && progress > 0) {
      // 最后一段按小数插值，描的动作才是连续的。
      final double t = (dots.length - 1) * progress - last;
      drawn.add(Offset.lerp(dots[last], dots[last + 1], t)!);
    }
    if (drawn.length < 2) {
      // 只有一段时画不出线，但点还是要落下，否则动画第一帧什么都没有。
      if (drawn.length == 1) {
        canvas.drawCircle(drawn.first, 1.6, Paint()..color = color);
      }
      return;
    }

    final Path path = Path()..moveTo(drawn.first.dx, drawn.first.dy);
    for (int i = 1; i < drawn.length; i++) {
      path.lineTo(drawn[i].dx, drawn[i].dy);
    }

    // 面积：闭合到零线。只铺 8% —— 再浓就会被读成「累计量」。
    final Path area = Path.from(path)
      ..lineTo(drawn.last.dx, plotHeight)
      ..lineTo(drawn.first.dx, plotHeight)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            color.withValues(alpha: 0.14),
            color.withValues(alpha: 0.02),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, plotHeight)),
    );

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 每个点落一个小圆点：只有线的话，两个月的落差会被读成「斜的」，
    // 有点才知道数据只发生在这些月份上。
    for (final Offset dot in dots) {
      canvas.drawCircle(dot, 2.4, Paint()..color = color);
      canvas.drawCircle(
        dot,
        1.2,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.9),
      );
    }
  }

  void _bar(
    Canvas canvas, {
    required double left,
    required double width,
    required int cents,
    required Color color,
    required double plotHeight,
    required bool dim,
    required double progress,
  }) {
    if (cents <= 0 || progress <= 0) return;
    final double ratio = (cents / axisMaxCents).clamp(0.0, 1.0);
    // 最小 2px：金额很小的月份也要看得见「这里有数」，否则和 0 无法区分。
    // 生长阶段按进度缩放高度，柱宽与圆角不变 —— 像从零线长出来，不是整体放大。
    final double h = (plotHeight * ratio).clamp(2.0, plotHeight) * progress;
    final Rect rect = Rect.fromLTWH(left, plotHeight - h, width, h);
    final RRect rounded = RRect.fromRectAndCorners(
      rect,
      topLeft: const Radius.circular(3),
      topRight: const Radius.circular(3),
    );
    canvas.drawRRect(
      rounded,
      Paint()..color = dim ? color.withValues(alpha: 0.35) : color,
    );
  }

  void _text(
    Canvas canvas,
    String text,
    double centerX,
    double top,
    double maxWidth, {
    required double fontSize,
    required Color color,
  }) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: text,
        // 用传进来的 labelStyle（含主题字体族），只覆盖字号：
        // 这里再新建一个裸 TextStyle 会把 fontFamily 丢掉。
        style: labelStyle.copyWith(fontSize: fontSize, color: color),
      ),
      textDirection: textDirection,
    )..layout(maxWidth: maxWidth);
    painter.paint(
      canvas,
      Offset(centerX - painter.width / 2, top),
    );
  }

  @override
  bool shouldRepaint(_TrendPainter old) {
    if (old.style != style) return true;
    if (old.axisMaxCents != axisMaxCents) return true;
    if (old.selectedMonth != selectedMonth) return true;
    if (old.progress != progress) return true;
    if (old.labelFade != labelFade) return true;
    if (old.spark != spark) return true;
    if (old.sparkColor != sparkColor) return true;
    if (old.points.length != points.length) return true;
    for (int i = 0; i < points.length; i++) {
      if (old.points[i].incomeCents != points[i].incomeCents) return true;
      if (old.points[i].expenseCents != points[i].expenseCents) return true;
      if (old.points[i].label != points[i].label) return true;
    }
    return old.incomeColor != incomeColor ||
        old.expenseColor != expenseColor ||
        old.gridColor != gridColor ||
        old.labelColor != labelColor ||
        old.labelStyle != labelStyle;
  }
}
