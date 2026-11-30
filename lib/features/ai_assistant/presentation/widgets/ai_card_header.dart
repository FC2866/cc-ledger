import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';

/// 「聊聊」里所有结果卡的统一头部（V34）。
///
/// 【为什么要有这个东西】改之前七张卡的标题行长着四种样子：
///   · 待记账、整理账单：26×26 的主色淡底方块 + 15 号图标 + 8 的间隔
///   · 预算水位、环比、占比、AI 分析：裸图标 16 + 6 的间隔，没有底
///   · 账户间转账：裸图标 17 + 6 的间隔
///   · 查账结果：干脆没有图标
/// 单张看都合理，一屏里同时出现两张（用户问一句「这个月花了多少」就会
/// 同时得到查账卡和 AI 卡）时，左边那条竖线对不齐、图标大小差 1～2dp、
/// 标题基线差 2dp —— 这就是「UI 没对齐」的实际来源，不是某一处写错了，
/// 是七处各写了一遍。
///
/// 【为什么选「有底方块」这一套】它在两种主题下都能一眼分清「这是哪张卡」，
/// 而裸图标在深色主题的 panel 底上会把视觉重量交给下面那行数字。七张卡
/// 里原本三张已经用了这套，改其余的比改这三张的代价小。
///
/// 【为什么不做成固定高度】右侧 trailing 有的是 16 号金额、有的是带 pad 的
/// 百分比胶囊、有的是按钮，硬钉 26 会把按钮压出溢出。Row 自己取最高那个，
/// 图标底固定 26，标题居中 —— 只要图标底和字号是同一套，行高自然一致。
class AiCardHeader extends StatelessWidget {
  const AiCardHeader({
    super.key,
    required this.icon,
    required this.title,
    this.iconTint,
    this.trailing,
    this.titleMaxLines = 1,
  });

  final IconData icon;
  final String title;

  /// 图标颜色。默认主色；AI 卡在等待态要退到中性，走这个口子。
  final Color? iconTint;

  /// 右侧内容（金额、百分比胶囊、按钮）。为 null 时不占位。
  final Widget? trailing;

  final int titleMaxLines;

  /// 图标底的边长。整理账单的计数行缩进按 26 + 8 算，改这里要同步改那边。
  static const double box = 26;

  /// 图标底与标题之间的间隔。
  static const double gap = 8;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color tint = iconTint ?? scheme.primary;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: box,
          height: box,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // 淡底跟着图标色走：AI 卡在等待态整块退成中性，才不会一半灰
            // 一半橙，看着像没对齐。
            color: tint.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          ),
          child: Icon(icon, size: 15, color: tint),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: Text(
            title,
            maxLines: titleMaxLines,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ),
        if (trailing != null) ...<Widget>[
          const SizedBox(width: gap),
          trailing!,
        ],
      ],
    );
  }
}
