import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_entry_gate.dart';
import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 环形图的一瓣。
@immutable
class DonutSlice {
  const DonutSlice({
    required this.label,
    required this.value,
    required this.color,
    this.key,
  });

  final String label;
  final int value;
  final Color color;
  final String? key;
}

/// 手写环形图（V18）。
///
/// 【为什么不引图表库】和 [TrendChart] 同一个理由：全项目零图表依赖，
/// 为一张环形图引 fl_chart 会把动画、触摸、主题整套带进来。这里只需要
/// 「按比例分段 + 中间留个洞放总额 + 点一瓣高亮」，两百行画完。
///
/// 【为什么是环形不是实心饼】实心饼的中心是一大块颜色，把「总额」这个
/// 最该被读到的数字逼到图外面；环形中间那块空白正好放它。而且环带窄，
/// 各瓣的角度差更容易看出来 —— 实心饼里两瓣的边界在视觉上会被面积骗。
///
/// 【为什么瓣与瓣之间留缝】相邻两瓣如果色相接近（分类色是按图标散列的，
/// 撞色不稀奇），没有缝就会连成一片，看起来像少了一类。
class DonutChart extends StatefulWidget {
  const DonutChart({
    super.key,
    required this.slices,
    this.size = 148,
    this.thickness = 18,
    this.centerTop,
    this.centerMain,
    this.centerBottom,
    this.selectedKey,
    this.onTapSlice,
    this.trackColor,
  });

  final List<DonutSlice> slices;
  final double size;
  final double thickness;

  /// 环内三行字：上面一行小标签、中间大数字、下面一行注脚。
  final String? centerTop;
  final String? centerMain;
  final String? centerBottom;

  /// 受控选中。给了就以它为准，配合 [onTapSlice] 做受控组件。
  final String? selectedKey;

  /// 点某一瓣时回调。再点同一瓣回调 null（取消选中）。
  final ValueChanged<DonutSlice?>? onTapSlice;

  /// 环底（没有数据或动画开始时露出来的那一圈）。
  final Color? trackColor;

  /// 两瓣之间的角度缝（弧度）。
  static const double gapRadians = 0.028;

  @override
  State<DonutChart> createState() => _DonutChartState();
}

class _DonutChartState extends State<DonutChart>
    // 入场和流光两条时间轴，所以不能用 Single 版。
    with
        TickerProviderStateMixin {
  String? _innerSelected;

  /// 入场：淡入 + 从 0.94 轻轻放大到 1，扇区同时从圆心扫满。
  ///
  /// 【扇区扫过（V27）】V26 时刻意没做，理由是「面积本身就是比例，扫的过程中
  /// 观众读到的是错的占比」。这条理由只在「扫完还停在半路」时成立：这条 sweep
  /// 是 420ms 的单调增长，结束时精确等于真实比例，中途也永远按同一比例缩小
  /// 每一瓣 —— 读者看到的是「这张图在长出来」，不是「这一瓣占 62%」。
  /// 所以现在每一瓣的弧长都乘 [_grow]，而且四瓣一起长、相对占比恒定。
  late final AnimationController _enter;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  /// 扇区填充进度：0 = 全空（只剩底环），1 = 精确比例。
  ///
  /// 和 [_fade] 同一条 [_enter]，只是换一条曲线：淡入用 easeOutCubic，
  /// 弧长用同一条就够了 —— 两种观感本来就该同步落地。
  late final Animation<double> _grow;

  /// 外环上那道光（V26 / V-9）。
  ///
  /// 【为什么另开一条 controller】入场 [_enter] 是 420ms 的淡入 + 微放大，
  /// 流光要 1200ms 绕完一整圈 —— 挂在同一条上，要么流光被压成 0.35 圈截断，
  /// 要么为了流光把入场拖到 1.2 秒。两个节拍，两条时间轴。
  ///
  /// 【有限帧】1200ms 后停在 1.0，不再调度，pumpAndSettle 与截图脚本都能收敛。
  late final AnimationController _orbit;

  String? get _selected => widget.selectedKey ?? _innerSelected;

  /// TickerMode 此刻是否允许这棵子树跑动画。
  ///
  /// 【为什么需要它】复盘页切段、记账页盖上来时，框架会把整棵子树的
  /// Ticker 静音。静音期间 _enter 的时间轴照走，重新可见的第一帧直接
  /// 到 1 —— 用户看到的是「环一出现就是满的」，生长等于没播。
  /// 记住这个开关，重新可见时把入场重放一遍。
  bool _visible = true;

  /// 入场是否已经真正起跑过一次（不是「被挡住时那次空转」）。
  bool _synced = false;

  @override
  void initState() {
    super.initState();
    // 【900ms 而不是 420ms】环图是沿圆周扫一圈，420ms 摊到 360° 上是
    // 857°/秒 —— 一道闪光过去，看不出「在填」。见 AppTheme.motionGrow。
    _enter = AnimationController(
      vsync: this,
      duration: AppTheme.motionGrow,
    );
    final CurvedAnimation curved =
        CurvedAnimation(parent: _enter, curve: AppTheme.motionCurve);
    _fade = curved;
    _scale = Tween<double>(begin: 0.94, end: 1).animate(curved);
    _grow = curved;
    _orbit = AnimationController(
      vsync: this,
      duration: AppTheme.motionOrbit,
    );
    // 入场不在这里起跑：首帧可能还被启动图 / 静音挡着（见
    // didChangeDependencies 里的 _synced 分支）。
  }

  @override
  void dispose() {
    _enter.dispose();
    _orbit.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 【可见 = 本 tab 被激活 且 本路由在最前】只认 TickerMode 不够：记账页是
    // push 上来的新路由，底下 IndexedStack 的 TickerMode 依然 enabled，数据
    // 一变环图就把 420ms 生长跑在记账页背后，用户回到首页只看得到静止的结果。
    // ModalRoute.of 读 _ModalScopeStatus（isCurrent），push/返回都会触发本方法。
    // gate：同 money_text —— 启动图盖着时环图的 420ms 生长会全部浪费在
    // 被遮住的区间，露出时已是满环。闸门关着当作不可见，开门重播。
    final bool visible = TickerMode.of(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        AppEntryScope.of(context);
    final bool reShown = visible && !_visible;
    _visible = visible;
    // 【静音时主动 stop】被 TickerMode 静音的 Ticker 不会推帧，但时间轴
    // 照走：一旦 forward 早就发出，解除静音的第一帧会按「已经过了多久」
    // 一次算到终点 —— 生长等于没播。这里在隐藏那一刻就停住，回来再重放。
    if (!visible) {
      if (_enter.isAnimating) _enter.stop();
      if (_orbit.isAnimating) _orbit.stop();
      return;
    }
    // 重新可见：把「长出来」再演一次。数据没变过一次重放，只是为了说明
    // 「这张图还在，比例还成立」。不看 _enter 的状态 —— 上一条已经把隐藏
    // 期间的播放停住，能走到这里的都是「该重新长一遍」的情况。
    // 【信息型动效只认应用内开关】系统动画缩放设成 0 会让 disableAnimations
    // 恒为真，环图就一辈子停在满环上。见 reduceInfoMotion 的注释。
    final bool still = reduceInfoMotion(context);
    // 【第一次真正可见】在这里起跑，而不是 initState：initState 时首帧
    // 可能还在启动图底下或 TickerMode 静音中，那时候 forward 出去的
    // 时间轴会在揭开的第一帧直接落到终点，生长等于没播。
    if (!_synced) {
      _synced = true;
      if (widget.slices.isNotEmpty && !still) {
        _enter.forward(from: 0);
        _orbit.forward(from: 0);
      }
      return;
    }
    if (reShown && widget.slices.isNotEmpty && !still) {
      _enter.forward(from: 0);
      _orbit.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(DonutChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部换了选中（比如切换支出/收入）就把内部那份丢掉。
    if (widget.selectedKey != oldWidget.selectedKey) {
      _innerSelected = null;
    }
    // 数据真的换了才重放：只是高亮变化不重放，否则点一瓣整张图闪一下。
    final int before = oldWidget.slices.length;
    final int after = widget.slices.length;
    final int beforeTotal = oldWidget.slices.fold<int>(
      0,
      (int sum, DonutSlice s) => sum + s.value,
    );
    final int afterTotal =
        widget.slices.fold<int>(0, (int sum, DonutSlice s) => sum + s.value);
    if ((before != after || beforeTotal != afterTotal) &&
        widget.slices.isNotEmpty) {
      // 被挡住时别空转：静音的 ticker 照走时间轴，重新可见的第一帧会
      // 直接到终点。重新可见那条路径（didChangeDependencies 的 reShown）
      // 本来就会从 0 重播一次，这里直接跳过即可。
      if (!_visible) return;
      _enter.forward(from: 0);
      // 换数据时外环重新绕一圈：这是同一次「图重画了」的一部分。
      _orbit.forward(from: 0);
    }
  }

  /// 把点击位置换算成第几瓣；落在环带之外返回 null。
  DonutSlice? _hitTest(Offset local, Size box) {
    final double total = widget.slices.fold<double>(
      0,
      (double sum, DonutSlice s) => sum + s.value,
    );
    if (total <= 0) return null;
    final Offset center = Offset(box.width / 2, box.height / 2);
    final Offset delta = local - center;
    final double outer = math.min(box.width, box.height) / 2;
    final double inner = outer - widget.thickness;
    // 环带外放宽 6px：手指点不到 1px 的边，收紧反而更难选中。
    final double distance = delta.distance;
    if (distance < inner - 6 || distance > outer + 6) return null;
    // 起点在正上方，顺时针：atan2 返回的是「右为 0」，加 pi/2 挪到「上为 0」。
    double angle = math.atan2(delta.dy, delta.dx) + math.pi / 2;
    if (angle < 0) angle += 2 * math.pi;
    double cursor = 0;
    for (final DonutSlice slice in widget.slices) {
      final double sweep = slice.value / total * 2 * math.pi;
      if (angle >= cursor && angle < cursor + sweep) return slice;
      cursor += sweep;
    }
    return null;
  }

  void _handleTap(Offset local, Size box) {
    final DonutSlice? hit = _hitTest(local, box);
    if (hit == null) return;
    final bool same = _selected == hit.key;
    setState(() => _innerSelected = same ? null : hit.key);
    widget.onTapSlice?.call(same ? null : hit);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final String? centerMain = widget.centerMain;
    // 静止：减弱动效时入场与流光都给终态。「减弱透明效果」只管玻璃材质，
    // 不参与这里的判断 —— 两件事绑在一起时，用户一开减透明就再也看不到动效。
    // 扇区扫过（V27）现在只在数据变化时扫一次，420ms 后即精确比例。
    final bool still = reduceInfoMotion(context);

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final Size box = Size(constraints.maxWidth, constraints.maxHeight);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (TapUpDetails d) => _handleTap(d.localPosition, box),
            child: FadeTransition(
              opacity: still ? const AlwaysStoppedAnimation<double>(1) : _fade,
              child: ScaleTransition(
                scale: still ? const AlwaysStoppedAnimation<double>(1) : _scale,
                child: CustomPaint(
                  painter: _DonutPainter(
                    slices: widget.slices,
                    thickness: widget.thickness,
                    selectedKey: _selected,
                    // 传 controller 本身当 repaint 源：流光每帧只重画这一层，
                    // 不重建 Widget 树（FadeTransition / ScaleTransition 只改图层）。
                    orbit: still ? null : _orbit,
                    grow: still ? null : _grow,
                    orbitColor: scheme.primary,
                    track: widget.trackColor ??
                        scheme.onSurfaceVariant.withValues(alpha: 0.14),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (widget.centerTop != null)
                          Text(
                            widget.centerTop!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.labelSmall?.copyWith(
                              fontSize: 10,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        if (centerMain != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Text(
                              centerMain,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.titleMedium?.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                        if (widget.centerBottom != null)
                          Text(
                            widget.centerBottom!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.labelSmall?.copyWith(
                              fontSize: 10,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.slices,
    required this.thickness,
    required this.selectedKey,
    required this.track,
    this.orbit,
    this.grow,
    required this.orbitColor,
  }) : super(repaint: Listenable.merge(<Listenable?>[orbit, grow]));

  final List<DonutSlice> slices;
  final double thickness;
  final String? selectedKey;
  final Color track;

  /// 外环流光进度（V26 / V-9）。null = 静止态，不画流光。
  final Animation<double>? orbit;

  /// 扇区填充进度（V27）。null = 静止态，直接按真实比例画。
  final Animation<double>? grow;

  /// 流光颜色。用 primary —— 它不承载数据，只是「我在看它」。
  final Color orbitColor;

  /// 流光的弧长（18°）。
  static const double orbitSweep = 18 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double outer = math.min(size.width, size.height) / 2;
    final double radius = outer - thickness / 2;

    // 先铺一整圈底色：没有数据时它就是「空环」，而不是一片虚无。
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..color = track,
    );

    final double total = slices.fold<double>(
      0,
      (double sum, DonutSlice s) => sum + s.value,
    );
    if (total <= 0) return;

    // 进度只缩每一瓣的弧长，不改分母：四瓣相对占比全程不变。
    final double progress = grow?.value.clamp(0.0, 1.0) ?? 1.0;
    if (progress <= 0) return;
    double start = -math.pi / 2;
    for (final DonutSlice slice in slices) {
      final double sweep = slice.value / total * 2 * math.pi * progress;
      if (sweep <= 0) continue;
      final bool highlighted = selectedKey != null && selectedKey == slice.key;
      final bool dimmed = selectedKey != null && selectedKey != slice.key;
      // 缝不能超过本瓣的一半，否则占比 0.3% 的那一瓣会被缝吃掉。
      final double gap =
          slices.length > 1 ? math.min(DonutChart.gapRadians, sweep * 0.4) : 0;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start + gap / 2,
        sweep - gap,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = highlighted ? thickness + 3 : thickness
          ..color = dimmed ? slice.color.withValues(alpha: 0.32) : slice.color,
      );
      start += sweep;
    }

    _paintOrbit(canvas, center, outer, radius);
  }

  /// 沿外环绕一圈的那道光（V26 / V-9）。
  ///
  /// 【为什么画在外环描边而不是扇区上】V19 定过「扇区面积本身就是比例，
  /// 扫一遍是让用户多等一次」。外环描边不承载任何数据，它说的只是
  /// 「这张图醒了」。跟着扇区走会被误读成「这一瓣在加载」。
  ///
  /// 【为什么先以 0.06 圆角描一遍再叠 0.5】单描一道半透明弧在浅色底上
  /// 几乎看不见；先铺一道极淡的整圈，光经过时才有「环在那儿」的参照。
  void _paintOrbit(
    Canvas canvas,
    Offset center,
    double outer,
    double radius,
  ) {
    final Animation<double>? animation = orbit;
    if (animation == null) return;
    // 弧画在环带外沿再往外 1.5px：压在扇区上会改掉那一瓣的颜色。
    final double ringRadius = radius + thickness / 2 + 1.5;
    if (ringRadius > outer + 4) return;
    final double t = animation.value.clamp(0.0, 1.0);
    if (t >= 1) return;
    // 走一整圈：起点 -pi/2（正上），顺时针推进 2π。
    final double head = -math.pi / 2 + 2 * math.pi * t;
    // 头尾各一段淡出，光带才有方向感（一条硬边的弧像进度条）。
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: head - orbitSweep,
        endAngle: head,
        colors: <Color>[
          orbitColor.withValues(alpha: 0),
          orbitColor.withValues(alpha: 0.55),
          orbitColor.withValues(alpha: 0.55),
          orbitColor.withValues(alpha: 0),
        ],
        stops: const <double>[0, 0.25, 0.75, 1],
      ).createShader(Rect.fromCircle(center: center, radius: ringRadius));
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: ringRadius),
      head - orbitSweep,
      orbitSweep,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) {
    return oldDelegate.selectedKey != selectedKey ||
        oldDelegate.thickness != thickness ||
        oldDelegate.track != track ||
        oldDelegate.slices != slices ||
        oldDelegate.orbitColor != orbitColor ||
        oldDelegate.grow != grow ||
        oldDelegate.orbit != orbit;
  }
}
