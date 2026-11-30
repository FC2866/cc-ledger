import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';

/// 记账页的标签行（V7 三）。
///
/// 形态照抄 [CustomKeypad] 上方那排「备注联想词」：一排可点的小胶囊，
/// 行内换行不滚动。区别是这里每个胶囊带一个 ×：联想词是「填进去」，
/// 标签是「挂上去」，挂错了要能当场摘掉。
///
/// 【为什么不做成输入框】见 TagPickerSheet 的注释：标签是偶尔用一次的
/// 动作，常驻输入框会让每次记账都多看一眼空框。
class TagField extends StatelessWidget {
  const TagField({
    super.key,
    required this.tags,
    required this.enabled,
    required this.onAdd,
    required this.onRemove,
  });

  final List<String> tags;
  final bool enabled;

  /// 点「加标签」：由外层收起自定义键盘、打开弹层、再把结果写回草稿。
  final VoidCallback? onAdd;

  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          for (final String tag in tags)
            _TagChip(
              tag: tag,
              enabled: enabled,
              onRemove: () => onRemove(tag),
            ),
          // 没有标签时按钮文案写完整：「加标签」三个字比一个 + 号
          // 更早让人知道这一行是干什么的。
          InkWell(
            key: const ValueKey<String>('add-tx-tag-add'),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            onTap: enabled ? onAdd : null,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: AppTheme.insetFill(scheme),
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                border: Border.fromBorderSide(
                  AppTheme.hairlineBorder(scheme, alpha: 0.6),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.add_rounded,
                    size: AppTheme.iconXs,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '标签',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.tag,
    required this.enabled,
    required this.onRemove,
  });

  final String tag;
  final bool enabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Container(
      key: ValueKey<String>('add-tx-tag-$tag'),
      padding: const EdgeInsets.only(left: 12, right: 6, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            tag,
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 2),
          InkWell(
            key: ValueKey<String>('add-tx-tag-remove-$tag'),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            onTap: enabled ? onRemove : null,
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(
                Icons.close_rounded,
                size: AppTheme.iconXs,
                color: scheme.primary.withValues(alpha: 0.8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
