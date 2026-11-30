import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';

/// 页头（V15）：34 号极粗大标题 + 13 号灰副标题 + 右侧动作区。
///
/// 【为什么不再用 AppBar】AppBar 的标题被 Material 钉死在 20 号、垂直居中在
/// 56 高的条里，整屏最上面那行永远是一行小字 —— 它长得像「工具栏」，
/// 不像「这一页的名字」。openGym 的做法是不要 AppBar：标题直接铺在内容上，
/// 34 号极粗，下面跟一行 13 号灰字说明「这一屏在看什么」。
///
/// 代价是滚动时标题会跟着走。这个 App 每一页都是短内容 + 少数几段，
/// 一屏就能看完，不需要「滚动后标题收缩成小条」那套。真需要时再上 Sliver。
///
/// [leading] 给二级页（从 tab 页 push 进去的）留返回位；[actions] 放
/// 一个到两个圆形图标按钮 —— 超过两个就不该放这儿，那是工具栏的事。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.leading,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 12, 16),
  });

  /// 页标题。34 号、w800 —— 这是全应用最大的一档字。
  final String title;

  /// 副标题。一行 13 号灰字，说清这一屏在看什么（不是标题的同义重复）。
  final String? subtitle;

  /// 右侧动作。建议 ≤2 个，用 [HeaderIconButton]。
  final List<Widget> actions;

  /// 左侧返回位。二级页传 [HeaderBackButton]。
  final Widget? leading;

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String? sub = subtitle;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (leading != null) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 4),
              child: leading!,
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 34 号在 320 窄屏上放不下四个汉字以外的标题，用 scaleDown
                // 兜底：整句等比缩一点，比省略号强 —— 标题被截成
                // 「流水明…」等于没有标题。
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: AppTheme.fontSizePageTitle,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                if (sub != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppTheme.fontSizePageSubtitle,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...<Widget>[
            const SizedBox(width: 8),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ],
      ),
    );
  }
}

/// 页头右侧的圆形图标按钮。
///
/// 36 的圆底 + 18 的图标：AppBar 里那种裸图标在 34 号标题旁边太轻，
/// 托一层 surfaceContainerHigh 的圆底才压得住。
class HeaderIconButton extends StatelessWidget {
  const HeaderIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.buttonKey,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;

  /// key 挂在按钮本体上（不是圆底），测试与无障碍都按它找。
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Widget button = IconButton(
      key: buttonKey,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: AppTheme.iconSm),
      color: scheme.onSurface,
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh,
        // 深色下 surfaceContainerHigh 就是 #2C2C2E，比页面亮一档；
        // 浅色下是 #F1F3F8，比白页暗一档。两个方向都「离开页面一层」。
        minimumSize: const Size(36, 36),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const CircleBorder(),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(left: 6, top: 6),
      child: button,
    );
  }
}

/// 二级页的圆形返回按钮。
class HeaderBackButton extends StatelessWidget {
  const HeaderBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return HeaderIconButton(
      icon: Icons.arrow_back_rounded,
      tooltip: '返回',
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
    );
  }
}
