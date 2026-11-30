import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 从某一点向外扩散一圈的确认光环（V26 / V-7）。
///
/// 【为什么不画在页面里】记账保存成功的下一刻页面就 pop 了。页面内任何
/// Stack 里的光效都会跟着这一页一起消失，用户只看到「闪了一下就没了」。
/// 挂到 [Overlay] 上，它活在 Navigator 之上，页面 pop 干净了光环还在。
///
/// 【为什么是一圈而不是一团】一团实心白光会盖住下面的按钮和金额；一圈
/// 2px 的描边只说自己「完成了」，不遮挡任何东西。半径从 0 扩到
/// [endRadius]、alpha 从峰值退到 0，读起来是「波出去了」，不是「亮了」。
///
/// 静止（reduceMotion）时**不挂任何东西**：这一下纯装饰 —— 所以它认
/// 系统动画缩放，与金额滚动、环图生长那类信息型动效不同档。
/// 少了它确认信息一样完整（震动 + 提示条 + 列表里的落笔光效都在）。
Future<void> showSuccessRipple(
  BuildContext context, {
  required Offset origin,
  double endRadius = 64,
  Color? color,
}) async {
  if (reduceMotion(context)) return;
  final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final Color ring = color ?? Theme.of(context).colorScheme.primary;
  final _RippleHandle handle = _RippleHandle();
  final OverlayEntry entry = OverlayEntry(
    builder: (BuildContext _) => _SuccessRipple(
      key: const ValueKey<String>('success-ripple'),
      origin: origin,
      endRadius: endRadius,
      color: ring,
      onDone: handle.finish,
    ),
  );
  handle.entry = entry;
  overlay.insert(entry);
  await handle.done;
}

/// 保证 OverlayEntry 只被移除一次。
///
/// 动画走完会回调一次；调用方等的那句 `await handle.done` 也可能在页面
/// 已经 pop、Widget 树换了一轮之后才回来。重复 remove() 会撞上
/// `OverlayEntry.remove()` 的断言。
class _RippleHandle {
  OverlayEntry? entry;
  final List<void Function()> _waiters = <void Function()>[];
  bool _finished = false;

  Future<void> get done {
    if (_finished) return Future<void>.value();
    final Completer<void> completer = Completer<void>();
    _waiters.add(completer.complete);
    return completer.future;
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    entry?.remove();
    entry = null;
    for (final void Function() resolve in _waiters) {
      resolve();
    }
    _waiters.clear();
  }
}

class _SuccessRipple extends StatefulWidget {
  const _SuccessRipple({
    super.key,
    required this.origin,
    required this.endRadius,
    required this.color,
    required this.onDone,
  });

  final Offset origin;
  final double endRadius;
  final Color color;
  final VoidCallback onDone;

  @override
  State<_SuccessRipple> createState() => _SuccessRippleState();
}

class _SuccessRippleState extends State<_SuccessRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppTheme.motionChart,
    );
    _controller.addStatusListener((AnimationStatus status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext _, Widget? __) {
          final double t = AppTheme.motionCurve.transform(_controller.value);
          // 半径与 alpha 用同一条曲线：先快后慢地张开，同时快速淡出。
          // alpha 用 (1 - t)^2 而不是 (1 - t)：线性淡出在尾段还留着一圈
          // 能看见的灰，收得不利落。
          final double radius = widget.endRadius * t;
          final double alpha = 0.55 * math.pow(1 - t, 2).toDouble();
          return Stack(
            children: <Widget>[
              Positioned(
                left: widget.origin.dx - radius,
                top: widget.origin.dy - radius,
                width: radius * 2,
                height: radius * 2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: widget.color.withValues(alpha: alpha),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
