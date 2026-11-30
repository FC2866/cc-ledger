import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 列表项首次出现时的入场动效：淡入 + 上移，按 index 递延 18ms。
///
/// 【为什么只给前几项】列表往下滚时每建一项都动一次，读起来像整页在抖。
/// 只让首屏那几项依次浮上来，超过 [maxStagger] 的项直接出现 ——
/// 用户已经在读内容了，这时候再给他一段动画，是在拖慢他。
///
/// 【为什么位移要小】位移越大越像「从别处飞进来」，那是营销页的手法。
/// 记账应用一天要翻好几次列表，动效只该负责说清「这一块刚才是空的，现在有了」，
/// 几个像素够眼睛察觉，不够让人分神。
///
/// 【为什么必须有限帧】整条链路（延迟 + 时长）最长 6×18+200 = 308ms 就结束，
/// 且每项只跑一次。挂循环动画在列表里，pumpAndSettle 会永远等不到静止帧。
class EntryFade extends StatefulWidget {
  const EntryFade({
    super.key,
    required this.index,
    required this.child,
    this.slide = 0.06,
    this.enabled = true,
  });

  /// 在列表里的位置。只用来算延迟，不参与其它逻辑。
  final int index;

  final Widget child;

  /// 上移距离，按子项高度的比例给。用比例不用像素是因为
  /// 同一条列表里行高不等（两行副标题的行更高），按像素给会让
  /// 高行看起来「动得更慢」。
  final double slide;

  final bool enabled;

  /// 最多递延几档。6 档 = 108ms，正好是一屏内能看清的节奏。
  static const int maxStagger = 6;

  /// 每档延迟。
  static const Duration stagger = Duration(milliseconds: 18);

  @override
  State<EntryFade> createState() => _EntryFadeState();
}

class _EntryFadeState extends State<EntryFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;

  /// 超过递延档位的项完全不动：滚动到第 20 行时不该再演一遍入场。
  bool get _skip => !widget.enabled || widget.index > EntryFade.maxStagger;

  /// 系统要求减少动效时，入场整段跳过。
  ///
  /// 只在 initState 判一次是不够的：用户可能切到无障碍设置再切回来，
  /// 那时依赖会变、didChangeDependencies 会被再调一次。
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    // 延迟不用 Future.delayed 实现：那会让「控制器跑完了」和「时间真的过去」
    // 变成两件事，测试里 pump 完还停在半路。这里把延迟并进总时长，
    // 再用 Interval 把前段留空，一个控制器管完整条时间线。
    final int slots = widget.index < 0 ? 0 : widget.index;
    final Duration delay = _skip ? Duration.zero : EntryFade.stagger * slots;
    final Duration total = delay + AppTheme.motionBase;
    final double begin = total.inMicroseconds == 0
        ? 0
        : delay.inMicroseconds / total.inMicroseconds;

    _controller = AnimationController(vsync: this, duration: total);
    final CurvedAnimation curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(begin, 1, curve: AppTheme.motionCurve),
    );
    _opacity = curved;
    _offset = Tween<Offset>(
      begin: Offset(0, widget.slide),
      end: Offset.zero,
    ).animate(curved);

    if (_skip) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduced = reduceMotion(context);
    if (reduced == _reduced) return;
    _reduced = reduced;
    if (reduced) {
      // 直接落到终态并停住：不重建 Widget 树（controller 已经建好了），
      // 只把时间线拨到底，视觉上等于「没有入场」。
      _controller.value = 1;
      _controller.stop();
    } else if (_controller.value < 1 && !_skip) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_skip || _reduced) return widget.child;
    // FadeTransition / SlideTransition 都是纯绘制变换：不参与布局，
    // 也不拦命中测试 —— 淡入到一半的列表项照样能点。
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _offset, child: widget.child),
    );
  }
}
