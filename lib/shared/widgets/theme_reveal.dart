/// 主题切换的「圆形铺开」转场（V30）。
///
/// 【要解决的事】深浅主题在 Flutter 里是**瞬间**换的：一帧之内页底从
/// #EFF2F8 跳到 #0E0E10，所有卡片投影整片消失。眼睛对「全局亮度突变」
/// 极其敏感 —— 这就是「切换很生硬」。不是配色不对，是没有过渡。
///
/// 【为什么不是淡入淡出】两张完全不同的画面交叉淡化，中间那两百毫秒会
/// 呈现一张既不是白天也不是黑夜的灰糊（白卡 α0.5 压深底 = 一片脏灰），
/// 像信号不好。所以这里用**遮盖**而不是混合：
///
///  1. 切换前把当前这一帧（旧主题）读成一张图；
///  2. 立刻切主题，新主题在下面正常渲染；
///  3. 旧图盖在最上层，只挖掉一个从手指位置出发、不断变大的圆。
///
/// 圆外是「旧的真实画面」，圆内是「新的真实画面」，两边永远都是各自完整
/// 的样子，中间没有一帧是混色。用户看到的就是新主题从点下去的地方漫开。
///
/// 【失败要能退化】toImage 在软件渲染 / 测试环境里会抛。拿不到图就直接
/// apply()，主题照常换，只是没有转场 —— 装饰性动画失败不能让人点不动。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
// RenderRepaintBoundary / RenderObject 来自 rendering，不是 material ——
// 少这一行，_capture() 里的类型判断会直接编译不过
// （type_test_with_undefined_name），转场整个失效。
import 'package:flutter/rendering.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 供任意后代调用的句柄。由 [ThemeRevealHost] 创建。
class ThemeRevealController {
  ThemeRevealController._(this._host);

  final _ThemeRevealHostState _host;

  /// 从 [origin] 这个控件所在的位置开始铺。
  ///
  /// 传控件而不是 Offset：onTap 里手上正好有这个控件的 context，
  /// 转全局坐标要 RenderBox，写在这里比每个调用方各写一遍可靠。
  Future<void> switchAt(BuildContext origin, Future<void> Function() apply) {
    Offset center = Offset.zero;
    final RenderObject? box = origin.findRenderObject();
    if (box is RenderBox && box.hasSize && box.attached) {
      center = box.localToGlobal(box.size.center(Offset.zero));
    }
    return _host.reveal(origin: center, apply: apply);
  }

  /// 从屏幕上的某个全局坐标开始铺。
  Future<void> switchFrom(Offset globalOrigin, Future<void> Function() apply) =>
      _host.reveal(origin: globalOrigin, apply: apply);
}

/// 把 [ThemeRevealController] 递给整棵树。
///
/// 用 InheritedWidget 而不是 Riverpod：它不是状态，是「此刻能不能演转场」
/// 的能力句柄；而且调用点在 onTap 里，本来就握着 context。
class ThemeRevealScope extends InheritedWidget {
  const ThemeRevealScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final ThemeRevealController controller;

  /// 拿不到时返回 null（被单独 pump 的页面、测试宿主）。
  /// 调用方必须能接受 null —— 那意味着「直接切，别演」。
  static ThemeRevealController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ThemeRevealScope>()?.controller;

  /// 一行做完「能演就演、不能演就直接切」。
  ///
  /// [origin] 建议传**按钮自己**的 context，圆从按钮长出来；
  /// 传整页 context 也行，那就从屏幕中心漫开。
  static Future<void> applyAt(
    BuildContext origin,
    Future<void> Function() apply,
  ) async {
    final ThemeRevealController? c = maybeOf(origin);
    if (c == null) {
      await apply();
      return;
    }
    await c.switchAt(origin, apply);
  }

  @override
  bool updateShouldNotify(ThemeRevealScope oldWidget) =>
      oldWidget.controller != controller;
}

/// 主题切换转场的宿主。挂在 MaterialApp.builder 里，包住整棵树。
///
/// 【为什么在 builder 而不是 main 外层】要截的图必须包含 Navigator、
/// 抽屉、弹层、底栏，而它们全在 MaterialApp 内部；同时 MediaQuery 和
/// Theme 也只有在 MaterialApp 内部才拿得到。builder 是这两件事唯一的交集。
class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({super.key, required this.child});

  final Widget child;

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _boundaryKey = GlobalKey();

  late final ThemeRevealController _controller = ThemeRevealController._(this);
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: AppTheme.motionThemeReveal,
    value: 1,
  );

  ui.Image? _snapshot;
  Offset _origin = Offset.zero;

  /// 递增令牌。切换被打断时，旧那一次不能再去清掉新一次的截图 ——
  /// 两次共用同一个 _snapshot 字段。
  int _token = 0;

  @override
  void dispose() {
    _anim.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  Future<void> reveal({
    required Offset origin,
    required Future<void> Function() apply,
  }) async {
    // 用户要求减少动效：不演，但要立刻切 —— 关掉的是演出，不是功能。
    if (reduceMotion(context)) {
      await apply();
      return;
    }
    final int token = ++_token;

    // 1) 先截旧画面。必须在 apply() 之前：切完这一帧就没了。
    final ui.Image? shot = await _capture();
    if (shot == null) {
      await apply();
      return;
    }
    if (!mounted || token != _token) {
      shot.dispose();
      return;
    }

    // 2) 切主题。旧图此刻还没盖上，同一帧里完成，没有中间态。
    await apply();
    if (!mounted || token != _token) {
      shot.dispose();
      return;
    }

    setState(() {
      _snapshot?.dispose();
      _snapshot = shot;
      _origin = origin;
    });

    _anim.duration = motionDuration(context, AppTheme.motionThemeReveal);
    try {
      await _anim.forward(from: 0).orCancel;
    } on TickerCanceled {
      // 被打断：新的一次自己会接管。
      return;
    }
    if (!mounted || token != _token) return;
    setState(() {
      _snapshot?.dispose();
      _snapshot = null;
    });
  }

  /// 把当前这一帧读成一张图。任何一步失败都返回 null。
  ///
  /// pixelRatio 封在 3.0：4K 屏上 3.5 倍整页截图要 40MB 显存，而这张图
  /// 只用 780ms，多出来的分辨率肉眼看不见。
  Future<ui.Image?> _capture() async {
    final BuildContext? boundaryContext = _boundaryKey.currentContext;
    final RenderObject? render = boundaryContext?.findRenderObject();
    if (render is! RenderRepaintBoundary) return null;
    if (!render.attached || render.debugNeedsPaint) return null;
    final double ratio = math.min(3.0, MediaQuery.devicePixelRatioOf(context));
    try {
      return await render.toImage(pixelRatio: ratio);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final ui.Image? shot = _snapshot;
    return ThemeRevealScope(
      controller: _controller,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          RepaintBoundary(key: _boundaryKey, child: widget.child),
          if (shot != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _anim,
                  builder: (BuildContext context, Widget? _) => CustomPaint(
                    painter: _RevealPainter(
                      snapshot: shot,
                      origin: _origin,
                      progress: _anim.value,
                      ring: dark
                          ? const Color(0x33FFFFFF)
                          : const Color(0x3320283A),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 把旧画面画满整屏，只挖掉一个不断变大的圆。
class _RevealPainter extends CustomPainter {
  const _RevealPainter({
    required this.snapshot,
    required this.origin,
    required this.progress,
    required this.ring,
  });

  final ui.Image snapshot;
  final Offset origin;
  final double progress;

  /// 圆边上那圈极淡的描边。
  ///
  /// 没有它，新旧两种底色如果恰好接近（深灰压深黑），边界会糊成一片，
  /// 看不出「有个东西漫过来」。一圈 20% 的亮边刚好把边界点出来，
  /// 又不会变成一条发光的线；随进度一起淡掉。
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || progress >= 1) return;

    final double maxRadius = _maxRadius(size, origin);
    // 【V30.1 曲线选择】用 quart 而不是 cubic。
    //
    // cubic 在 progress=0.3 时已经把半径推到 0.657，前三分之一就走完
    // 三分之二的画面 —— 读起来是「唰一下」，之后一大段几乎不动，于是等长
    // 的动画反而显得「前面太快、后面发呆」。quart 同样的 0.3 只到 0.76 的
    // 0.53，起步更收敛，尾部更绵长，配上 780ms 就是匀速偏慢地漫过来。
    //
    // 仍然必须是「out」类曲线：圆是从手指那一点长出来的，起手越慢，按下后
    // 越像没反应。in-out 那类不能用。
    final double eased = Curves.easeOutQuart.transform(progress);
    final double radius = maxRadius * eased;

    final Path full = Path()..addRect(Offset.zero & size);
    final Path hole = Path()
      ..addOval(Rect.fromCircle(center: origin, radius: radius));
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, full, hole));
    canvas.drawImageRect(
      snapshot,
      Offset.zero & Size(snapshot.width.toDouble(), snapshot.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();

    if (radius > 0.5 && radius < maxRadius - 1) {
      canvas.drawCircle(
        origin,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = ring.withValues(alpha: ring.a * (1 - eased)),
      );
    }
  }

  /// 从 [origin] 到最远那个角的距离 —— 圆要大到能盖满整屏。
  static double _maxRadius(Size size, Offset origin) {
    double best = 0;
    for (final Offset corner in <Offset>[
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ]) {
      final double d = (corner - origin).distance;
      if (d > best) best = d;
    }
    return best;
  }

  @override
  bool shouldRepaint(_RevealPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.snapshot != snapshot ||
      oldDelegate.origin != origin;
}
