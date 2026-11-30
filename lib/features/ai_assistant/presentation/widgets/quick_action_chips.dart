/// 「聊聊」的快捷起手胶囊（V30）。
///
/// 【为什么不写成按钮组】这一页的起点是「我不会打字，但我知道我要干什么」。
/// 空态给一排说人话的句子（午饭 28 / 这个月餐饮花了多少），点一下就把那句话
/// 填进输入框发出去 —— 用户看到的是「我说了一句」，而不是「我点了一个功能」。
/// 按钮组会把这件事读成导航。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/pressable_scale.dart';

/// 一颗快捷起手胶囊。
@immutable
class AssistantQuickAction {
  const AssistantQuickAction({
    required this.id,
    required this.label,
    required this.prompt,
    this.icon,
  });

  /// 稳定 id，用来拼测试 key（assistant-quick-<id>）。
  final String id;

  /// 胶囊上显示的字。
  final String label;

  /// 点下去真正发出去的那句话。可以和 [label] 不同 ——
  /// 标签要短，prompt 要给解析器足够上下文。
  final String prompt;

  final IconData? icon;
}

/// 一排（或多行）快捷胶囊。
class QuickActionChips extends StatelessWidget {
  const QuickActionChips({
    super.key,
    required this.actions,
    required this.onTap,
    this.padding = EdgeInsets.zero,
    this.alignment = WrapAlignment.start,
  });

  final List<AssistantQuickAction> actions;
  final ValueChanged<AssistantQuickAction> onTap;
  final EdgeInsetsGeometry padding;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: alignment,
        children: <Widget>[
          for (final AssistantQuickAction action in actions)
            _Chip(action: action, onTap: () => onTap(action)),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.action, required this.onTap});

  final AssistantQuickAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final IconData? icon = action.icon;
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('assistant-quick-' + action.id),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
            decoration: AppTheme.insetDecoration(
              scheme,
              radius: AppTheme.radiusPill,
              darkAlpha: 0.45,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 15, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                ],
                Text(
                  action.label,
                  style: TextStyle(
                    fontSize: AppTheme.fontSizeLabel + 1,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
