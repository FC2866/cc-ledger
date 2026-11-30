import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../widgets/ledger_backdrop.dart';

/// 全站统一的页面转场（第二批 A1）。
///
/// 为什么不用默认的 MaterialPageRoute：
/// 1. Android 默认的 ZoomPageTransitionsBuilder 会把旧页横向缩到 95%，中文小字在
///    缩放采样里会发虚 —— AppTheme.pageTransitionsTheme 的注释记过这件事；
/// 2. 13 处 push 各自跟着平台默认时长走，和 AppTheme.motionPage 不是同一套拍子，
///    进出页面的节奏与组件内部动效对不上。
///
/// 这里的做法：
/// - 新页从右侧 6% 滑入并淡入（起始不透明度 0.72，不从 0 起，避免旧页整段透出重影）；
/// - 旧页在被压住时左移 2%，形成层次；
/// - 位移只用平移，不缩放，文字不会发虚；
/// - 时长与曲线取 AppTheme.motionPage / motionCurve；
/// - 有限帧：动画结束即停，pumpAndSettle 不会挂；
/// - iOS / macOS 上委托给 CupertinoPageTransitionsBuilder —— 系统侧滑返回手势
///   就长在那个转场里，换掉转场等于把手势一起换掉。
class AppPageRoute<T> extends MaterialPageRoute<T> {
  AppPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });

  /// 新页滑入的起始横向偏移，按页面宽度取比例。
  static const Offset enterFrom = Offset(0.06, 0);

  /// 旧页被压住时的横向偏移。比新页小，形成层次而不是整体平移。
  static const Offset exitTo = Offset(-0.02, 0);

  /// 新页起始不透明度。
  static const double enterOpacity = 0.72;

  @override
  Duration get transitionDuration => AppTheme.motionPage;

  @override
  Duration get reverseTransitionDuration => AppTheme.motionPage;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 【V29 / 返回闪烁】页面自己必须是「不透明」的。
    // V28 把 scaffoldBackgroundColor 改成了透明，底纹统一铺在
    // MaterialApp.builder 里 —— 于是所有页面的底座都是透明的。
    // 转场期间下层路由仍在绘制，透明底座会把下面那一页的卡片
    // 原样透上来（推入时是新页盖着旧页，返回时是旧页盖着新页），
    // 两条路由的内容叠在一起，读起来就是「闪一下」。
    // 给每条路由自己补一层同样的底纹，转场时它就是一块实心纸，
    // 只负责把自己滑出去/淡出去，不会和下面那页互相影印。
    final Widget opaqueChild = LedgerBackdrop.opaqueWrap(
      dark: Theme.of(context).brightness == Brightness.dark,
      child: child,
    );

    final TargetPlatform platform = Theme.of(context).platform;
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      return const CupertinoPageTransitionsBuilder().buildTransitions<T>(
        this,
        context,
        animation,
        secondaryAnimation,
        opaqueChild,
      );
    }

    final Animation<double> enter = CurvedAnimation(
      parent: animation,
      curve: AppTheme.motionCurve,
    );
    final Animation<double> exit = CurvedAnimation(
      parent: secondaryAnimation,
      curve: AppTheme.motionCurve,
    );

    // 【V29 / 返回闪烁】入场那段淡入只能在「进」的时候发生。
    // 反向时 animation 从 1 走回 0，同一个 Tween 会变成 1 → 0.72，
    // 被压在下面的上一页就从那 28% 里透出来 —— 读起来是「返回时闪一下」。
    // 页面自己的底色是透明的（由 LedgerBackdrop 统一铺在 MaterialApp.builder 里），
    // 所以这一点透明度会实打实把下页的卡片影印上来，不是看不见的细节。
    final Animation<double> fade = _ReturnFade(
      animation,
      enter,
      Tween<double>(begin: enterOpacity, end: 1),
    );

    return SlideTransition(
      position: Tween<Offset>(begin: Offset.zero, end: exitTo).animate(exit),
      child: SlideTransition(
        position:
            Tween<Offset>(begin: enterFrom, end: Offset.zero).animate(enter),
        child: FadeTransition(
          opacity: fade,
          child: opaqueChild,
        ),
      ),
    );
  }
}

/// 进场给淡入，退场换成淡出。
///
/// 【为什么不能把 Tween 直接交给 FadeTransition】反向播放页面转场时
/// `animation` 会从 1 退回 0，同一个 Tween 就变成 1 → 0.72。于是返回的
/// 最后三百毫秒里，下面的页面会从那 28% 里透上来 —— 用户看到的是「页面闪了一下」。
/// 更难看的是末帧：被压住的页面还停在 6% 外、72% 不透明，然后整块消失，
/// 边缘会跳 20 多个像素。本项目页面底色是透明的（由 LedgerBackdrop 统一铺），
/// 这点透明度会实打实把下页的卡片影印上来。
///
/// 【退场为什么是淡到全透明】入场需要淡入，是为了遮住新页还在 6% 外面那一下；
/// 退场时页面已经在屏幕上了，没有东西需要遮。淡到 0 的好处是终态与「被移除」
/// 完全一致 —— 最后一帧本来就是看不见的，移除时不会跳。
class _ReturnFade extends Animation<double>
    with AnimationWithParentMixin<double> {
  _ReturnFade(this.parent, this._curved, this._tween);

  @override
  final Animation<double> parent;

  /// 进场用的曲线动画。淡入必须走曲线（那一段要「进得快」），
  /// 淡出不能 —— 见 [value] 里的说明。
  final Animation<double> _curved;

  final Tween<double> _tween;

  /// 退场时开始淡出的进度点（0~1，按进场动画的原始 value 计）。
  /// 0.18 对应 AppTheme.motionPage(240ms) 的最后约 43ms。
  static const double _tailFade = 0.18;

  @override
  double get value {
    switch (parent.status) {
      case AnimationStatus.forward:
      case AnimationStatus.completed:
        return _tween.transform(_curved.value);
      case AnimationStatus.reverse:
        // 【V30 / 返回闪烁·第二次】退场不能再「整个过程都在淡」。
        // 上面那一版把 reverse 直接交给 parent.value，等于让上一页在整整
        // 240ms 里从全不透明线性淡到 0 —— 期间它的底纹、卡片、图标都是半透明的，
        // 下面那页的卡片就隔着一层雾影印上来，两张页面叠着读（截图里「钱花在哪」
        // 透在「周期账单规则」下面），这就是用户说的「返回时闪一下」。
        // 现在的做法：前面的 82% 一路保持不透明，只在最后 18% 淡掉 ——
        // 那一段只有约 40ms，用来遮住「页面还停在 6% 外就被移除」的那一下位移，
        // 肉眼看到的是一次滑出，不是一次溶解。
        // 这里用 parent（原始进度）而不是 _curved：easeOutCubic 在尾部
        // 抬得极快（v=0.08 时曲线值已 0.23），拿曲线值除 0.18 会一直
        // 顶在 1 上，直到最后十几毫秒才突然掉下去 —— 那不是淡出，是闪断。
        return (parent.value / _tailFade).clamp(0.0, 1.0);
      case AnimationStatus.dismissed:
        return 0;
    }
  }
}
