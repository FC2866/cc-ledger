import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 扫过一层高光的容器（V26 / V-1、V-5）。
///
/// 【它解决什么】「这块东西刚刚变了」这件事，靠颜色突变传递最廉价，也最吵。
/// 扫一道光过一遍，看的人知道「这儿有动静」，但看完就忘 —— 因为它没有
/// 说任何话，只是经过。
///
/// 【为什么是一个共享组件】概览卡（12s 一趟，常驻）和新落下的那笔流水
/// （600ms，一次性）要的是同一件事，只是一个循环一个不循环。写两遍必然
/// 一份用 [Interval]、一份自己算 t，第二个改参数时忘了同步。
///
/// 【静止的条件】[enabled] 为 false、或者系统开了「减弱动态效果」—— 任一
/// 成立就**返回原样的 child**：不建 layer、
/// 不调度帧。注意是静止不是减速：减速照样每帧回调，省不了电，而且会让
/// 测试里的 pumpAndSettle 永远等不到静止帧（见 [SkeletonBox] 的教训）。
class SheenSweep extends StatefulWidget {
  const SheenSweep({
    super.key,
    required this.child,
    this.alpha = 0.06,
    this.color = Colors.white,
    this.duration = AppTheme.motionSheen,
    this.travel = 1.0,
    this.widthFactor = 0.18,
    this.repeat = false,
    this.enabled = true,
    this.curve = AppTheme.motionCurveSoft,
  });

  final Widget child;

  /// 光带最亮处的 alpha。深色底要更暗的、浅色底要更亮的，由调用方给。
  final double alpha;

  /// 光带的颜色。默认纯白（无色相的「亮」，不是「反光」）。
  final Color color;

  /// 一趟（或一个循环）的时长。
  final Duration duration;

  /// 一个 [duration] 里真正用来行走的比例（0~1）。
  ///
  /// 0.66 就是「走 2/3、剩下的时间什么都不画」—— 常驻光带必须留出
  /// 空白期，连续不断地扫会变成节奏器，眼睛会跟着数。
  final double travel;

  /// 光带宽度占整块宽度的比例。
  final double widthFactor;

  /// 是否循环。常驻（概览卡）为 true，一次性（新流水）为 false。
  final bool repeat;

  final bool enabled;

  /// 行走的缓动。
  ///
  /// 卡片上的常驻光带用 [AppTheme.motionCurveSoft]（两头慢、中间快，像呼气）；
  /// 底栏的折射用线性 —— 折射是「光在水里平移」，匀速才像环境光，
  /// 带加减速会读成「有东西经过」。
  final Curve curve;

  @override
  State<SheenSweep> createState() => _SheenSweepState();
}

class _SheenSweepState extends State<SheenSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _still = true;
  bool _synced = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 【扫光走 reduceInfoMotion】光带是这一版界面的主要视觉语言（概览卡、
    // 底栏胶囊、按钮高光都靠它）。系统动画缩放被设成 0 的机型上
    // reduceMotion 恒真，那一整层光就全没了，界面读起来是一堆静止灰块。
    final bool still = !widget.enabled || reduceInfoMotion(context);
    if (_synced && still == _still) return;
    _synced = true;
    _still = still;
    if (still) {
      _controller.stop();
      _controller.value = 0;
    } else if (widget.repeat) {
      _controller.repeat();
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(SheenSweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
      if (!_still) {
        if (widget.repeat) {
          _controller.repeat();
        } else {
          _controller.forward(from: 0);
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) return widget.child;

    final double travel = widget.travel.clamp(0.05, 1.0);
    final double halfWidth = (widget.widthFactor.clamp(0.04, 0.9)) / 2;

    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                // 【只重建这一层】AnimatedBuilder 的 builder 里不能出现 child
                // 以外的任何 widget —— 每帧重建整棵子树比不动画还贵。
                builder: (BuildContext _, Widget? __) {
                  // 越过 travel 就是「停」的那一段：整条带子不画，不是停在
                  // 终点。停在终点会留下一条贴边的白痕，读起来像卡片边没对齐。
                  if (_controller.value > travel) {
                    return const SizedBox.shrink();
                  }
                  final double t = widget.curve
                      .transform((_controller.value / travel).clamp(0.0, 1.0));
                  // 12° 的斜带：轴从左上走到右下，每前进一格 y 只让 x 偏 0.21。
                  // 轴越接近水平，带子越竖；纯水平就成了竖直光栅，像进度条。
                  final double x = -2.6 + 4.2 * t;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(x, -0.21),
                        end: Alignment(x + 2, 0.21),
                        colors: <Color>[
                          widget.color.withValues(alpha: 0),
                          widget.color.withValues(alpha: widget.alpha),
                          widget.color.withValues(alpha: 0),
                        ],
                        stops: <double>[
                          0.5 - halfWidth,
                          0.5,
                          0.5 + halfWidth,
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 让 child 外面那圈描边自己呼吸（V26 / V-3，热力图的「今天」）。
///
/// 【为什么不用 AnimatedContainer 反复改 border】热力图有 42 格，每格都是
/// 一个 AnimatedContainer。让「今天」那格每 2.4 秒重建一次，等于每帧把
/// 相邻几格的装饰也重新比较一遍；而且 alpha 来回插值会被 Flutter 判成
/// 「新值」，整格重新 paint。
///
/// 这里反过来：child 一动不动，只在它上面盖一层只画描边的 CustomPaint，
/// 把 painter 的 repaint 直接指向 controller —— 每帧只重画这一圈线，
/// 连 Layout 都不跑。
class PulseGlow extends StatefulWidget {
  const PulseGlow({
    super.key,
    required this.child,
    required this.color,
    this.minAlpha = 0.30,
    this.maxAlpha = 0.60,
    this.period = AppTheme.motionPulse,
    this.radius = AppTheme.radiusSmall,
    this.borderWidth = 1,
    this.enabled = true,
  });

  final Widget child;
  final Color color;
  final double minAlpha;
  final double maxAlpha;
  final Duration period;
  final double radius;
  final double borderWidth;
  final bool enabled;

  @override
  State<PulseGlow> createState() => _PulseGlowState();
}

class _PulseGlowState extends State<PulseGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _still = true;
  bool _synced = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.period);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool still = !widget.enabled || reduceInfoMotion(context);
    if (_synced && still == _still) return;
    _synced = true;
    _still = still;
    if (still) {
      _controller.stop();
      _controller.value = 0;
    } else {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _PulseBorderPainter(
                progress: _controller,
                color: widget.color,
                minAlpha: widget.minAlpha,
                maxAlpha: widget.maxAlpha,
                radius: widget.radius,
                width: widget.borderWidth,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PulseBorderPainter extends CustomPainter {
  _PulseBorderPainter({
    required this.progress,
    required this.color,
    required this.minAlpha,
    required this.maxAlpha,
    required this.radius,
    required this.width,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final double minAlpha;
  final double maxAlpha;
  final double radius;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    // 正弦而不是线性：线性往返在折返点速度不为零，会「咯」一下；
    // 正弦两端速度天然为零，看起来才是呼吸。
    final double wave = 0.5 - 0.5 * math.cos(progress.value * 2 * math.pi);
    final double alpha = minAlpha + (maxAlpha - minAlpha) * wave;
    final RRect frame = RRect.fromRectAndRadius(
      Rect.fromLTWH(
          width / 2, width / 2, size.width - width, size.height - width),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color.withValues(alpha: alpha),
    );
  }

  @override
  bool shouldRepaint(_PulseBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.minAlpha != minAlpha ||
      oldDelegate.maxAlpha != maxAlpha ||
      oldDelegate.radius != radius ||
      oldDelegate.width != width;
}
