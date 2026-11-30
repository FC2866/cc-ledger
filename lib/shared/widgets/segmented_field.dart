import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../../features/projects/data/models/project_model.dart';

/// 回本口径选择器：一次性投入 / 持续投入 / 混合投入。
///
/// 【为什么不用 SegmentedButton】三个选项每个都有 4 个字的标签加一行解释，
/// 挤在一行里中文会换行，换行后三格高度不一致，按钮就歪了。
/// 竖排的三张卡片每张都占满宽度，解释能写完整，点哪儿都不会点错。
///
/// 【为什么解释必须写在选项上】这三个词本身不解释，用户只能靠猜；
/// 而猜错的代价不是这一格填错，是整个项目的看板从进度条换成日维度图，
/// 之后每次打开项目都在看一套自己没选过的指标。
class BreakEvenBasisField extends StatelessWidget {
  const BreakEvenBasisField({
    super.key,
    required this.value,
    required this.onChanged,
    this.fieldKey,
  });

  final BreakEvenBasis value;
  final ValueChanged<BreakEvenBasis> onChanged;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Column(
      key: fieldKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '钱是怎么花的',
          style: typography.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        for (final BreakEvenBasis basis in BreakEvenBasis.values) ...<Widget>[
          _BasisOption(
            basis: basis,
            selected: basis == value,
            onTap: () => onChanged(basis),
          ),
          if (basis != BreakEvenBasis.values.last) const SizedBox(height: 6),
        ],
      ],
    );
  }
}

class _BasisOption extends StatelessWidget {
  const _BasisOption({
    required this.basis,
    required this.selected,
    required this.onTap,
  });

  final BreakEvenBasis basis;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    // 未选中是「凹进去的槽」，走 insetFill：原来那句
    // surfaceContainerHighest + alpha 在深色下比页面亮、浅色下比页面暗，
    // 同一行代码在两种模式里语义是反的。描边也只在浅色给 —— 深色下
    // 三张卡片的灰边会把这一列画成表格。
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.10)
          : AppTheme.insetFill(scheme, darkAlpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        side: selected
            ? BorderSide(color: scheme.primary.withValues(alpha: 0.55))
            : AppTheme.hairlineBorder(scheme, alpha: 0.5),
      ),
      child: InkWell(
        key: ValueKey<String>('basis-option-${basis.value}'),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 单选语义用图标而不是 Radio：Radio 会额外占一行高度，
              // 而且在这个尺寸下点击热区只覆盖圆点本身，用户点文字没反应。
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppTheme.iconSm,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      basis.label,
                      style: typography.bodyMedium?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      basis.hint,
                      style: typography.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
