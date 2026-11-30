import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 按压时轻微缩小的可点区域。
///
/// 【为什么不用 InkWell 的 splash 就够】**splash 是从触点扩散的水波，它在
/// 松手之后还在动**。记账页一天要点十几次，每次点完还要看半秒涟漪，久了就是
/// 噪声。这里换成一个更安静、也更符合物理直觉的反馈：手指按下，整块往下压
/// 1.5%，松手回弹 —— 像按一个有厚度的键，而不是戳一层水面。
///
/// 【为什么用 Listener 而不是 GestureDetector】Listener 只旁听指针事件，
/// 不参与手势竞争，所以里面的 InkWell / 按钮照常拿到 onTap，外层列表照常
/// 能滑。GestureDetector 会在列表里和滚动抢手势，那才是真的会坏。
///
/// 动画是有限帧的（120ms 一次，不循环），列表里挂它不会让 pumpAndSettle 卡住。
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.scale = 0.985,
    this.enabled = true,
  });

  final Widget child;

  /// 按下时的缩放比例。0.985 在 320 宽屏上是 5px，刚好能看见；
  /// 再小就有「这块要塌了」的错觉。
  final double scale;

  final bool enabled;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // opaque：子组件自己不吃点击时（纯 SizedBox、纯文字块），Listener 仍然
      // 收得到指针事件。默认的 deferToChild 要求子组件先命中，像空白的卡片
      // 就按不出反馈。opaque 只是把这一层加进命中路径，不参与手势竞争，
      // 里面的 InkWell 与外面的滚动都不受影响。
      behavior: HitTestBehavior.opaque,
      // 只用 down / up / cancel 三个事件：move 在滑动列表时也会来，
      // 跟进去处理就会和滚动打架。手指滑走时系统会发 cancel，够了。
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      // 系统的「减少动效」开关打开时不做形变：缩放在这类用户身上会带来
      // 眩晕感，而且按压反馈本身是「锦上添花」，不是必须传达的信息。
      child: AnimatedScale(
        scale: _pressed && !reduceMotion(context) ? widget.scale : 1,
        duration: motionDuration(context, AppTheme.motionFast),
        curve: AppTheme.motionCurve,
        child: widget.child,
      ),
    );
  }
}
