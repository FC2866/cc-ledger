import 'package:flutter/material.dart';

/// 应用内的「减少动效」覆盖值（V14 / P2-5）。
///
/// 【为什么还要一个自己的开关】系统级开关是「整台设备」的宣告，可它藏在
/// 辅助功能里三四层深处 —— 用户觉得这个 App 的入场动画晃眼，不该被要求
/// 先去系统设置里关掉所有应用的动画。这里给一个应用内开关，默认「跟随系统」：
/// 不表态的人行为和以前一模一样，表过态的人只影响这一个 App。
///
/// 传 null 表示跟随系统 —— 这一层只在非 null 时覆盖，所以「关掉应用内开关」
/// 不会把系统已经打开的减弱设置一起顶掉。
class ReduceMotionScope extends InheritedWidget {
  const ReduceMotionScope({
    super.key,
    required this.overrideValue,
    required super.child,
  });

  /// true 强制减弱、false 强制不减弱、null 跟随系统。
  final bool? overrideValue;

  /// 读最近的覆盖值。没有这一层时返回 null（= 跟随系统）。
  static bool? maybeOverrideOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ReduceMotionScope>()
      ?.overrideValue;

  @override
  bool updateShouldNotify(ReduceMotionScope oldWidget) =>
      oldWidget.overrideValue != overrideValue;
}

/// 用户是否要求「减少动效」。
///
/// 系统级开关（iOS 辅助功能里的「减弱动态效果」、Android 的「移除动画」）
/// 会落到 [MediaQueryData.disableAnimations]，桌面端另有
/// [MediaQueryData.accessibleNavigation]。两个都读，任一为真即视为要减弱。
///
/// 【V14 / P2-5】先看应用内覆盖（[ReduceMotionScope]），它非 null 时直接返回；
/// 为 null 才落到系统值。顺序不能反：反了的话应用内开关永远关不掉一个
/// 系统层面已经打开的减弱设置。
///
/// 【在哪用】只用在「装饰性动效」上：入场淡入、按压回弹、图表从基线长出来、
/// 键盘滑入、骨架屏扫光。**不**用在状态切换上 —— 数字从 A 变到 B 本身是信息，
/// 关掉动效只是让它瞬间到位，不能变成不更新。所以这里给的永远是「时长归零 /
/// 直接落终值」，不是「不执行这段逻辑」。
///
/// 用法：
/// ```dart
/// EntryFade(index: i, enabled: !reduceMotion(context), child: row)
/// ```
bool reduceMotion(BuildContext context) {
  final bool? forced = ReduceMotionScope.maybeOverrideOf(context);
  if (forced != null) return forced;
  final MediaQueryData? mq = MediaQuery.maybeOf(context);
  if (mq == null) return false;
  return mq.disableAnimations || mq.accessibleNavigation;
}

/// 按减弱动效开关把时长收成零。
///
/// 装饰性时长走这一档：选择器展开、键盘滑入、按压回弹、热力图染色。
/// 这些是「手感」，系统说不要就不要 —— 真要的是信息型动效，那几处
/// 单独用 [reduceInfoMotion] 判（金额滚动、环图生长、扫光）。
Duration motionDuration(BuildContext context, Duration duration) =>
    reduceMotion(context) ? Duration.zero : duration;

/// 「信息型动效」是否关闭 —— 只认应用内开关，**不看**系统动画缩放。
///
/// 【为什么必须和 [reduceMotion] 分成两个】
/// 系统的「动画时长缩放 = 0」是两个完全不同的人做出来的两件同名事：
/// 一个是前庭敏感 / 晕动症患者在辅助功能里主动选择的「我不要动」；
/// 另一个是省电模式、开发者选项、部分国产 ROM 的默认值 —— 用户根本
/// 不知道它被关了，也从没表态过。
///
/// 落到 Flutter 里两者都变成 [MediaQueryData.disableAnimations] = true，
/// 于是记账 App 的「结余从 0 滚到真实数字」「环图从空长到满」也跟着一起
/// 消失 —— 可这两件事不是装饰，它们是**把静态数字翻译成可读变化**的
/// 唯一手段。删掉以后用户看到的就是「怎么什么都没动」。
///
/// 所以这里划一条线：
/// - 装饰性动效（按压回弹、列表入场、骨架屏扫光、tab 缩放、转场）
///   继续走 [reduceMotion]，系统说不要就别要，那是无障碍该有的样子；
/// - 信息型动效（金额滚动、图表生长、数值变色的白光、光带扫过）
///   走这里 —— 只有用户在**本应用**的设置里亲手关掉才停。
///
/// 应用内「减少动效」选「减少」时本方法同样返回 true，那一档仍然有效。
bool reduceInfoMotion(BuildContext context) =>
    ReduceMotionScope.maybeOverrideOf(context) ?? false;

/// 信息型动效的时长：减弱时归零。
Duration infoMotionDuration(BuildContext context, Duration duration) =>
    reduceInfoMotion(context) ? Duration.zero : duration;
