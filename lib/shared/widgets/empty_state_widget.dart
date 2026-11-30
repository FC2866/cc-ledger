import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';

/// 统一空状态（指令 16）。
///
/// 【为什么抽出来】改之前全应用有四个各写各的空态：首页、项目 Hub、账户页、
/// 流水明细页。图标大小 40/48/56 三种、文案语气三种、间距三种 —— 用户每翻一页
/// 都像换了个 App。空态是最容易被截图传播的界面，它必须长一个样。
///
/// 【构成】矢量图标（圆形淡底）+ 标题 + 提示小字 + 可选快捷动作。
/// 不用图片资源：一个插画 PNG 在深色模式下要么发白要么发灰，矢量图标跟着
/// [ColorScheme] 走，深浅两套主题自动对齐。
///
/// 【为什么不给所有空态都配按钮】只有「用户能立刻做点什么」的页面才给。
/// 账户页的空态如果配一个「新建账户」按钮，会和右下角的 FAB 打架。
class EmptyStateWidget extends StatelessWidget {
  const EmptyStateWidget({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.compact = false,
  });

  /// 图标。用 Material 内置矢量图标，深浅主题自动换色。
  final IconData icon;

  /// 一句话说清「这里是空的」。
  final String title;

  /// 一句更轻的引导，说清「怎么让它不空」。
  final String? hint;

  /// 快捷动作按钮文案（null 表示不给按钮）。
  final String? actionLabel;

  final VoidCallback? onAction;

  final IconData? actionIcon;

  /// 紧凑模式：用在列表内部的局部空态（比如「已停用」区），
  /// 不做垂直居中、间距减半。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: compact ? 56 : 76,
          height: compact ? 56 : 76,
          decoration: BoxDecoration(
            // 图标底衬用 primary 的极淡色：深浅两套主题下都不会糊成一团，
            // 也比纯灰底更有「这是个有性格的空页面」的观感。
            color: scheme.primary.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            // 以前是 26/34 两个值，两档密度两套数；统一读 iconEmpty。
            size: AppTheme.iconEmpty,
            color: scheme.primary.withValues(alpha: 0.85),
          ),
        ),
        SizedBox(height: compact ? 12 : 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: (compact
                  ? theme.textTheme.bodyMedium
                  : theme.textTheme.titleMedium)
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (hint != null) ...<Widget>[
          SizedBox(height: compact ? 4 : 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              hint!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
        if (actionLabel != null && onAction != null) ...<Widget>[
          SizedBox(height: compact ? 12 : 20),
          FilledButton.tonalIcon(
            onPressed: onAction,
            // 【tonal 要守住自己的语义（V13）】主题给 FilledButton 统一设了
            // 主色底（按压时底色转深）。tonal 的背景同样会被主题盖掉，
            // 于是「存一份」变成主色底 + 近白字，对比度 1.5:1，看着像禁用。
            // 空态按钮本来就该比主按钮轻一档，这里显式还原淡底深字。
            //
            // 【V16 改色】原来用 secondaryContainer（紫 #2E2A5E）。V15 把
            // 强调色换成橙之后，一屏里唯一那颗按钮是紫的，像另一个 App 的
            // 组件掉进来了。改成强调色 16% 淡底 + 强调色字：仍然是「比主
            // 按钮轻一档」，但读得出属于这套配色。
            style: FilledButton.styleFrom(
              backgroundColor: scheme.primary.withValues(alpha: 0.16),
              foregroundColor: scheme.primary,
            ),
            icon: Icon(actionIcon ?? Icons.add_rounded, size: AppTheme.iconSm),
            label: Text(actionLabel!),
          ),
        ],
      ],
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Center(child: content),
      );
    }
    // 非紧凑态：可滚动 + 居中。用 LayoutBuilder + ConstrainedBox 而不是
    // 直接 Center，是因为在键盘弹起 / 小屏横屏时 Center 会把内容压扁溢出。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight.isFinite
                  ? (constraints.maxHeight - 48).clamp(0, double.infinity)
                  : 0,
            ),
            child: Center(child: content),
          ),
        );
      },
    );
  }
}
