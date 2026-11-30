import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';

/// 分类 / 账户的颜色身份。
///
/// 【为什么按 icon 字符串取色】
/// 分类 id 是随机生成的（uuid），换个账本全变；名字用户可以随时改。
/// 只有图标键是稳定的枚举值（见 [LedgerIcons.table]，注释写明「只往后加、
/// 不要改名」），拿它算 hue 才能做到「同一个分类在任何页面、任何账本
/// 都是同一个颜色」，而且不占数据库字段、不需要迁移。
///
/// 【为什么是 hue 而不是从调色板里挑】
/// 分类有 60 多个图标，手写一张色表既难维护也容易撞色。把图标键散列到
/// 0-360 的 hue 上，再固定饱和度与亮度，出来的颜色天然分布均匀，且
/// 深浅两套主题共用同一 hue —— 切换主题时颜色身份不漂移。
class CategoryTint {
  const CategoryTint._();

  /// 转账固定用副色：它不是「某个分类」，是账户之间的搬运，
  /// 给它一个专属颜色比随机 hue 更容易一眼认出来。
  static const Color _transfer = AppTheme.brandSecondary;

  /// 取一个稳定的色相（0-360）。
  ///
  /// FNV-1a 32 位：乘法 + 异或，几十个键上分布足够散，且跨平台结果一致
  /// （String.hashCode 在 Dart 里不保证跨版本稳定，不能用）。
  static int hueOf(String? iconKey) {
    if (iconKey == null || iconKey.isEmpty) return -1;
    int hash = 0x811c9dc5;
    for (final int unit in iconKey.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash % 360;
  }

  /// 图标底色：同色系、低透明度，压在卡片上不抢戏。
  static Color background(BuildContext context, String? iconKey) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    if (iconKey == 'transfer') {
      return _transfer.withValues(alpha: 0.16);
    }
    final int hue = hueOf(iconKey);
    if (hue < 0) {
      // 未分类：不参与颜色身份，保持中性灰 —— 它本来就不是一个「类」。
      return scheme.surfaceContainerHighest.withValues(alpha: 0.55);
    }
    return foreground(context, iconKey).withValues(alpha: 0.16);
  }

  /// 图标本身。
  ///
  /// 深色主题的底很暗，色要提亮（lightness 0.62）；浅色主题的底很亮，
  /// 同样的亮度会糊掉，压到 0.40 才够沉。饱和度也分开给：深色下 0.42
  /// 足够分辨又不荧光，浅色下 0.45 才能在白底上立住。
  static Color foreground(BuildContext context, String? iconKey) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    if (iconKey == 'transfer') return _transfer;
    final int hue = hueOf(iconKey);
    if (hue < 0) return scheme.onSurfaceVariant;
    return foregroundOfHue(context, hue);
  }

  /// 按色相直接取前景色。
  ///
  /// 【为什么单独暴露这一层】构成图要在一张图里放 5-6 个分类，散列出来的
  /// 色相偶尔会挨得很近（比如「进货/材料」和「购物」差不到 10 度），
  /// 两个大扇区同色就等于没分。构成图会先按这个函数取基色，撞色时把
  /// 后一个往后挪一点再取 —— 挪的是色相，不是另起一套色板，
  /// 所以它在流水列表里仍然是那个分类的颜色。
  static Color foregroundOfHue(BuildContext context, int hue) {
    final bool isDark =
        Theme.of(context).colorScheme.brightness == Brightness.dark;
    return HSLColor.fromAHSL(
      1,
      (hue % 360).toDouble(),
      isDark ? 0.42 : 0.45,
      isDark ? 0.62 : 0.40,
    ).toColor();
  }
}
