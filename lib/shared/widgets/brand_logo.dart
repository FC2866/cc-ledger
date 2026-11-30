import 'package:flutter/material.dart';

/// 品牌标识：桌面图标上的同一张图，应用内共用一份。
///
/// 资源是透明底的蓝色图形，底色由调用方给 —— 抽屉头部是渐变卡、
/// 关于页是纯色面板，两者底色不同，图自己不带背景才不会打出补丁。
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 44, this.color});

  /// 图形最长边（正方形画布）。
  final double size;

  /// 非空时把图形整体染成这个颜色；空则用资源本身的蓝。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Widget image = Image.asset(
      'assets/branding/app_icon_foreground.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.high,
      isAntiAlias: true,
    );
    if (color == null) return SizedBox(width: size, height: size, child: image);
    return SizedBox(
      width: size,
      height: size,
      child: ColorFiltered(
        colorFilter: ColorFilter.mode(color!, BlendMode.srcIn),
        child: image,
      ),
    );
  }
}
