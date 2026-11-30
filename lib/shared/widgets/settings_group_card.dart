import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';

/// 设置类页面的分组卡片（V28）。
///
/// 【为什么抽成共享组件】设置页在 V27 把「一条横线串十行」改成了分组卡片，
/// 但账本设置页是照着更早的版本写的 —— 同样是设置类入口，一个是有卡片的
/// 分组，一个还是裸列表铺在页底。用户从设置页点进去会以为进了另一个 App。
/// 视觉规范只留一份，两页共用，改一次两边都跟上。
///
/// 行与行之间只在浅色下留一条 hairline —— 深色的分层靠色阶，1px 灰边在
/// #0F1115 上会画成表格线（见 [AppTheme.hairlineBorder]）。
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color? line = AppTheme.hairlineBorder(scheme).color;
    return Padding(
      // 左右 12 + 卡片内 ListTile 自带的 16 = 28 的内容缩进，
      // 和页头的 16 不对齐也没关系：卡片边界本身就是那一层的对齐线。
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 18),
      child: DecoratedBox(
        decoration: AppTheme.panelDecoration(scheme),
        // ClipRRect 放在 DecoratedBox 里面：投影由 DecoratedBox 自己画，
        // 剪在外面会把浅色那层极轻的阴影一起剪掉，卡片就又贴回页底了。
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          // 【为什么里面还要一层 Material】ListTile 的水波纹画在最近的
          // Material 祖先上，中间的 DecoratedBox 有底色就会把水波纹整个
          // 盖住 —— 框架会为此直接抛断言。塞一层透明 Material 当「画布」，
          // 水波纹就落在卡片底色之上，视觉与原来一致。
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < children.length; i++) ...<Widget>[
                  if (i > 0 && line != null)
                    Divider(height: 1, thickness: 1, color: line),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 每行左侧那枚正方形色块（V27）。
///
/// 【为什么不用裸图标】一页里十几行同尺寸的图标，全是灰线框时整页没有
/// 视觉锚点，读者只能靠读字找目标。给每行的图标一块实色底，颜色就成了
/// 索引：蓝色那几行跟账户有关、红色那行是危险操作。图标本身仍是白描边，
/// 不复用品牌色 —— 它不表达状态，只负责让人认路。
class SettingsIconTile extends StatelessWidget {
  const SettingsIconTile(
    this.icon,
    this.tint, {
    super.key,
    this.size = defaultSize,
  });

  final IconData icon;
  final Color tint;

  /// 边长。设置页 28（行内没有副标题，行更矮），账本设置页 34。
  final double size;

  static const double defaultSize = 28;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(8),
      ),
      // 图标取色块边长的 0.6：28 → 17，34 → 20，两块看起来是同一个比例。
      child: Icon(icon, size: size * 0.6, color: Colors.white),
    );
  }
}

/// 设置类页面的色板（V27）。
///
/// 【为什么用固定色而不是主题色】这一排色块的职责是「让眼睛认路」：一眼扫
/// 过去，蓝色那几行是账户、绿色是标签、红色是危险 —— 颜色是索引，不是装饰。
/// 如果全部跟着主题色走，四组十几行会齐刷刷变成一个颜色，索引就没了。
/// 亮度按 sRGB 调过，浅色底与深色底上都够白字读得清。
class SettingsTileTint {
  const SettingsTileTint._();

  static const Color blue = Color(0xFF0A84FF);
  static const Color green = Color(0xFF30A14E);
  static const Color orange = Color(0xFFFF9F0A);
  static const Color purple = Color(0xFFBF5AF2);
  static const Color teal = Color(0xFF1FA2B8);
  static const Color indigo = Color(0xFF5E5CE6);
  static const Color gray = Color(0xFF8E8E93);
  static const Color red = Color(0xFFFF453A);
}

/// 分组标题（V27）。
///
/// 【为什么是灰字而不是品牌色】分组名不是可点的东西，也不承载状态；用强调色
/// 写它，等于让六行标题跟每一行里的开关抢同一份注意力。13 号灰字让视线先
/// 落在卡片里的内容上，标题只在需要定位的时候才出现。
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleGap = 2,
  });

  final String title;
  final String? subtitle;

  /// 标题与说明之间那道缝。说明会折行的地方给大一点（4），
  /// 否则第一行看起来像标题的下标。
  final double subtitleGap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
          if (subtitle != null) ...<Widget>[
            SizedBox(height: subtitleGap),
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
