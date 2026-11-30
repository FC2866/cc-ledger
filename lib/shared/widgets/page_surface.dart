import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../../app/glass_effect_provider.dart';

/// 页面内容纸（V51）。
///
/// 【它解决的是什么】四个 tab 里「聊聊」和「设置」原来是两块实底矩形：
/// 页头下面的内容区自己刷了一层 surfaceBase，一直铺到屏幕边缘。它把底纹
/// 整片盖死，于是这一屏看起来像「一张贴在纸上的黑卡」，不像同一张纸的
/// 延续。首页与复盘页没有这层 —— 于是四个 tab 之间切换时，两页是「浮在
/// 纹理上的卡片」，两页是「实底色块」。
///
/// 【做法】页头留在底纹上，页头以下整块内容放进这张纸：微透的底（浅色
/// 0.84 白、深色 0.72 页面色）+ 22 圆角 + 一圈 hairline。底纹的斜纹与
/// 网点从纸下面透出来一点点 —— 只透一点点，透多了正文就糊了。
///
/// 【为什么不给这张纸做模糊】一整屏的 BackdropFilter 是每帧一次 saveLayer，
/// 那是低端机上第一个掉帧的地方（见 [AppTheme.glassLayer] 的注释）。这张纸
/// 盖住的是几乎均匀的底纹，模糊它得到的还是同样的底纹，收益为零、代价是全屏。
/// 所以这里只做半透明，模糊留给小面积的浮层。
///
/// 【为什么设置里「实底背景」能关掉它】那个开关的语义是「别让我看见透明
/// 效果」，用户真的关掉时，这张纸要退回实底，否则它在两页上都不听话。
class PageSurface extends StatelessWidget {
  const PageSurface({
    super.key,
    required this.child,
    this.radius = 22,
    this.margin = const EdgeInsets.symmetric(horizontal: 10),
  });

  final Widget child;

  /// 圆角。默认 22 —— 与 [AppTheme.radiusDialog] 同档：整页大小的面用 14 的
  /// 卡片半径会像一块没剪角的板子，用 999 又成了胶囊。
  final double radius;

  /// 左右各留 10：纸的边缘要能被看见，贴边就没有「一张纸」的形状了。
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isDark = scheme.brightness == Brightness.dark;
    final bool glass = GlassScope.of(context);
    final BorderRadius shape = BorderRadius.vertical(
      top: Radius.circular(radius),
      bottom: Radius.circular(radius),
    );
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.pageSurfaceFill(scheme, translucent: glass),
          borderRadius: shape,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : scheme.outlineVariant.withValues(alpha: 0.45),
            width: 0.5,
          ),
        ),
        child: ClipRRect(
          borderRadius: shape,
          // 里面那一层透明 Material 是给 ListTile 的水波当画布用的：
          // 中间的 DecoratedBox 有自己的底色，水波画在它下面就被盖住了
          // （框架会为此直接抛断言）。与 SettingsGroupCard 同一处理。
          child: Material(
            type: MaterialType.transparency,
            child: child,
          ),
        ),
      ),
    );
  }
}
