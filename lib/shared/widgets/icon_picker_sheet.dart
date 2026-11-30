import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';
import 'ledger_icons.dart';

/// 按用途分组的暗色图标选择器（指令 21）。
///
/// 用底部弹层而不是对话框：图标网格天生是「扫一眼挑一个」的动作，
/// 弹层能从底部滑出来、能拖到全屏，比一个居中固定高度的小窗更好用。
///
/// 返回值是图标键（'restaurant' 这种稳定字符串），取消返回 null。
Future<String?> showIconPickerSheet(
  BuildContext context, {
  String? selected,
  String title = '选择图标',
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext context) => _IconPickerSheet(
      selected: selected,
      title: title,
    ),
  );
}

class _IconPickerSheet extends StatelessWidget {
  const _IconPickerSheet({required this.selected, required this.title});

  final String? selected;
  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Container(
      key: const ValueKey<String>('icon-picker-sheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.78,
      ),
      // 【V23 / P4】顶沿一道微拟态高光。底色原本深色走 surfaceRaised、
      // 浅色走 scheme.surface；[AppTheme.sheetDecoration] 的浅色基色是
      // _lightRaised，比纯 surface 亮一档，图标格子压在上面才分得开。
      decoration: AppTheme.sheetDecoration(scheme),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // 拖拽把手：告诉用户这层能往下推走。
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
              child: Row(
                children: <Widget>[
                  Text(
                    title,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const ValueKey<String>('icon-picker-close'),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: <Widget>[
                  for (final LedgerIconGroup group in LedgerIcons.groups)
                    _GroupSection(
                      group: group,
                      selected: selected,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupSection extends StatelessWidget {
  const _GroupSection({required this.group, required this.selected});

  final LedgerIconGroup group;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
          child: Text(
            group.label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 0.6,
            ),
          ),
        ),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // 一行 6 个：手机窄屏也能一屏看全一组，不用横向滑。
            const int columns = 6;
            const double gap = 10;
            final double cell =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: <Widget>[
                for (final String key in group.keys)
                  SizedBox(
                    width: cell,
                    height: cell,
                    child: _IconCell(
                      iconKey: key,
                      selected: key == selected,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _IconCell extends StatelessWidget {
  const _IconCell({required this.iconKey, required this.selected});

  final String iconKey;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: LedgerIcons.labelOf(iconKey),
      selected: selected,
      button: true,
      child: GestureDetector(
        key: ValueKey<String>('icon-option-$iconKey'),
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(iconKey),
        child: AnimatedContainer(
          duration: motionDuration(context, AppTheme.motionFast),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.18)
                : AppTheme.raisedFill(scheme),
            shape: BoxShape.circle,
            // 常驻一条透明边：null → 1.5 的切换会让图标在格子里挪半像素。
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Center(
            child: LedgerIcon(
              iconKey,
              size: AppTheme.iconLg,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
