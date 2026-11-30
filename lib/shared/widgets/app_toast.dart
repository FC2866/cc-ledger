import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../../app/glass_effect_provider.dart';

/// 全局轻量提示（指令 16）。
///
/// 【为什么不直接用 SnackBar】默认 SnackBar 贴着屏幕底部、还会把 FAB 顶上去；
/// 记账页底部正是数字键盘与「完成」键，一条提示盖上来会挡住用户下一次点击。
///
/// 所以这里的约定是：
/// - **浮动**（`behavior: floating`）+ 底部留白，浮在 FAB / 键盘之上；
/// - **圆角 12**、暗色高对比、无 action、无关闭按钮；
/// - **2 秒**（成功类 1.6 秒就够，但统一 2 秒更好预期）；
/// - 连续调用会**顶掉上一条**，不排队 —— 排队会让提示比动作晚好几秒出现。
///
/// 【例外：带操作按钮时】批量操作、快照这类「做完了但你可能想反悔」的提示
/// 会带一个「看快照」入口。这类提示停留 5 秒，否则手指还没抬起来就没了。
/// 仍然只留一个按钮：SnackBar 的动作区多放两个就会被挤成换行。
///
/// 【带动作也必须自己消失】Flutter 的 SnackBar 只要带了 action，`persist`
/// 默认就是 true，到点只 return、不收起（见 _show 里的长注释）。所以这里
/// 每一处 SnackBar 都显式写 `persist: false`：撤销窗口有 5 秒，但绝不会有
/// 一条提示挂在屏幕底部等用户手动关。
class AppToast {
  const AppToast._();

  static const Duration duration = Duration(seconds: 2);

  /// 带操作按钮时的停留时长。
  static const Duration actionDuration = Duration(seconds: 5);

  /// 成功。绿色系的勾号图标，但不用刺眼的纯绿。
  static void success(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _show(
      context,
      message,
      icon: Icons.check_circle_outline,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 中性信息。
  static void info(BuildContext context, String message) {
    _show(context, message, icon: Icons.info_outline);
  }

  /// 失败。红色系图标，但底色仍走 surface，避免整条提示变成一块红布。
  static void error(BuildContext context, String message) {
    _show(context, message, icon: Icons.error_outline, isError: true);
  }

  static void _show(
    BuildContext context,
    String message, {
    required IconData icon,
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 深色模式下用 surfaceContainerHighest 才有「浮起来」的感觉；
    // 浅色模式用 inverseSurface 让提示从页面里跳出来。
    final bool isDark = theme.brightness == Brightness.dark;
    final Color background =
        isDark ? scheme.surfaceContainerHighest : scheme.inverseSurface;
    final Color foreground =
        isDark ? scheme.onSurface : scheme.onInverseSurface;
    final Color accent = isError ? scheme.error : foreground;
    final bool hasAction = actionLabel != null && onAction != null;
    // 【V23 / P4】玻璃开着时，提示条改成「透 + 模糊」的一枚药丸。
    //
    // 做法是把 SnackBar 自己的底去掉（backgroundColor 透明、contentPadding 归零），
    // 再把整块内容包进 ClipRRect → BackdropFilter。不能只改 backgroundColor：
    // 那只能得到一层半透明色，底下滚动的文字照样清晰地从提示里穿过去，
    // 看起来像贴了张塑料片，而不是一块玻璃。
    //
    // 形状、圆角、描边一个都没变 —— 用户关掉「减弱透明」时只失去模糊与
    // 半透，不会看到提示条「换了个样子」。
    final bool glass = GlassScope.of(context);

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // 顶掉上一条：连续两次操作不该看到两条提示叠在一起。
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey<String>('app-toast'),
          // 玻璃档下这两项都交给内容自己画：底色透明、内边距归零，
          // 整枚药丸由下面的 ClipRRect + BackdropFilter + DecoratedBox 组成。
          backgroundColor: glass ? Colors.transparent : background,
          content: _Surface(
            glass: glass,
            scheme: scheme,
            isDark: isDark,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: AppTheme.iconSm, color: accent),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 动作按钮必须自己染成高对比色：默认它会继承 inversePrimary，
          // 落在深色 surfaceContainerHighest 上几乎看不见。
          action: hasAction
              ? SnackBarAction(
                  label: actionLabel,
                  textColor: isDark ? scheme.primary : scheme.inversePrimary,
                  onPressed: onAction,
                )
              : null,
          behavior: SnackBarBehavior.floating,
          elevation: 0,
          // 【I7 修复】带 action 的 SnackBar，框架层的 `persist` 默认是 true
          // —— `snack_bar.dart` 的构造函数里写着 `persist = persist ?? action != null`，
          // 而 `ScaffoldMessengerState.build` 里计时器到点的回调第一句就是
          // `if (snackBar.persist) return;`，连 `hideCurrentSnackBar` 都不调。
          // 结果：带「撤销 / 看快照」的提示**永远不会自己消失**，只能等用户
          // 点按钮或手动滑走。这就是「删完一笔，底部那条弹窗一直挂着」的真因。
          // 显式传 false：带动作也照样 5 秒后自动收起，撤销窗口就是那 5 秒。
          duration: hasAction ? actionDuration : duration,
          persist: false,
          // 【位置上移】原先 24 只用来看「别贴屏幕底」，可记账 App 每一页底部
          // 都压着一条浮动底栏（64 高 + 14 间隙）或记一笔页的提交条，提示落在
          // 它们后面，用户只看到半截。改成「底栏高度 + 间隙 + 一点呼吸」，再叠
          // 上系统手势条的安全区，任何一页都稳稳浮在内容之上。
          // 【位置上移】原先 24 只看「别贴屏幕底」，可每一页底部都压着一条浮动
          // 底栏（64 高 + 14 间隙）或记一笔页的提交条，提示落在它们后面只剩半截。
          // 56 是「底栏之上再留一口气」，真机再叠加手势条安全区一起算。
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            56 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          // 玻璃档的内边距搬进 _Surface 里（见下），这里必须归零，
          // 否则 BackdropFilter 只包住文字、没包住那圈留白，模糊区就成了
          // 药丸正中的一小块，四周留出半透明的硬边。
          padding: glass
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusField),
            // 玻璃档的描边由 glassDecoration 画在内层，这里再画一圈就会
            // 得到一条 1px 的双线（外圈还有 SnackBar 自己的圆角裁剪）。
            side: glass
                ? BorderSide.none
                : BorderSide(
                    color: scheme.outlineVariant
                        .withValues(alpha: isDark ? 0.5 : 0.35),
                  ),
          ),
        ),
      );
  }
}

/// 提示条本体：玻璃档 = 裁剪 + 模糊 + 玻璃底，实底档 = 一层普通底色。
///
/// 抽成一个组件而不是在 _show 里写三元：两条路径的内边距、圆角、描边必须
/// 完全一致，分开写迟早会有一侧漏掉一个 0.5px 的边。
class _Surface extends StatelessWidget {
  const _Surface({
    required this.glass,
    required this.scheme,
    required this.isDark,
    required this.child,
  });

  final bool glass;
  final ColorScheme scheme;
  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Color solid =
        isDark ? scheme.surfaceContainerHighest : scheme.inverseSurface;
    final Widget padded = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: child,
    );
    if (!glass) {
      return ColoredBox(
        color: solid,
        child: SizedBox(width: double.infinity, child: padded),
      );
    }
    return AppTheme.glassLayer(
      radius: AppTheme.radiusField,
      // toast 面积小、停留 2 秒，用最小档就够：sigma 再高，模糊的结果在
      // 这么小一块里根本看不出差别，白付一次 saveLayer。
      sigma: AppTheme.blurSm,
      child: DecoratedBox(
        decoration: AppTheme.glassDecoration(
          scheme,
          radius: AppTheme.radiusField,
          // 【可读性】提示条是一枚只有 2 秒寿命的小药丸，底下却是滚动的流水
          // 或图表；0.88 / 0.82 的底色让深色模式下的提示几乎溶进背景，用户报
          // 「几乎完全看不到」。要的是「透一点、但字必须一眼读到」：底色抬到
          // 0.96，模糊照留 —— 玻璃感来自模糊后的光晕，不来自让底下的字透上来。
          lightAlpha: 0.96,
          darkAlpha: 0.96,
          // 【浅色必须是深底药丸】glassDecoration 的默认浅色底是纯白，而提示
          // 条前景取的是 onInverseSurface（#F2F3F7）——近白字压白底约 1.07:1，
          // 白天模式下等于看不见。整站只有提示条需要「浅色模式也用深底」，
          // 所以用 base 覆盖成 inverseSurface，模糊与半透照旧。
          base: isDark ? null : scheme.inverseSurface,
        ),
        child: SizedBox(width: double.infinity, child: padded),
      ),
    );
  }
}
