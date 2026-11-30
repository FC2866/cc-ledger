import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/month_stepper.dart';
import '../../domain/analytics_span.dart';

/// 复盘页左上角的时间口径条（V19）。
///
/// 三件事挤在一行里，顺序就是"先定口径、再定具体哪一段"：
/// 左边「月 / 年」胶囊定口径，右边步进器在那一段里前后翻，
/// 中间那段文字可以点开，直接挑某个具体的月或年。
///
/// 【为什么不继续用 MonthStepper 自带的 onLabelTap】那个位置原来放的是
/// 「点回本月」。现在标签要承担「挑一个月份」，两个动作挤同一个触点，
/// 手指没法只点到一个 —— 回到本月改成末尾那颗图标。
///
/// 【V22 / L16 起它常驻，而不是翻走了才出现】改之前这颗按钮按
/// `showReset: !atCurrent` 挂载 —— 于是「能回到现在」这件事本身也得
/// 先翻走才看得见，用户根本不知道有这个出口，只能一格一格翻回来。
/// 现在它一直在，且在当前周期里是灰的：位置稳定（不会让步进器左右跳），
/// 状态自明（灰 = 你已经在这了）。用图标而不是文字，是因为 320 窄屏上
/// 「2026 年 12 月」+ 月/年胶囊已经占满一行，再挂三个汉字会把标签挤到换行。
class PeriodHeader extends StatelessWidget {
  const PeriodHeader({
    super.key,
    required this.span,
    required this.month,
    required this.onSpanChange,
    required this.onPick,
    required this.onPrev,
    required this.onNext,
    required this.onReset,
    this.prevEnabled = true,
    this.nextEnabled = true,
    this.atCurrent = true,
    this.prevKey,
    this.labelKey,
    this.nextKey,
  });

  final AnalyticsSpan span;

  /// 当前锚点。年口径下只用 year。
  final DateTime month;

  final ValueChanged<AnalyticsSpan> onSpanChange;
  final VoidCallback onPick;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onReset;

  final bool prevEnabled;
  final bool nextEnabled;

  /// 是否已经站在当前月/今年。
  ///
  /// true 时「回到现在」那颗按钮置灰（而不是消失）：它点了没有任何变化，
  /// 但消失会让同行控件左右跳一格，且下次翻走时用户得重新找它。
  final bool atCurrent;

  final Key? prevKey;
  final Key? labelKey;
  final Key? nextKey;

  String get label => span == AnalyticsSpan.year
      ? month.year.toString() + ' 年'
      : month.year.toString() + ' 年 ' + month.month.toString() + ' 月';

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        _SpanToggle(current: span, onSelect: onSpanChange),
        const SizedBox(width: 6),
        Expanded(
          child: MonthStepper(
            label: label,
            onPrev: onPrev,
            onNext: onNext,
            // 点标签 = 直接挑某个月/某一年。步进器只借它的排版与箭头。
            onLabelTap: onPick,
            labelTooltip: span == AnalyticsSpan.year ? '选年份' : '选月份',
            prevKey: prevKey,
            labelKey: labelKey,
            nextKey: nextKey,
            prevEnabled: prevEnabled,
            nextEnabled: nextEnabled,
            prevSemanticLabel: span == AnalyticsSpan.year ? '上一年' : null,
            nextSemanticLabel: span == AnalyticsSpan.year ? '下一年' : null,
          ),
        ),
        // 常驻的「回到现在」。已在当前周期时 onPressed 为 null：
        // Material 自带禁用态会把它压到 onSurface 的 38%，不必再手调颜色 ——
        // 手调反而会在浅色主题下和禁用态游标打架。
        IconButton(
          key: const ValueKey<String>('analytics-reset-period'),
          onPressed: atCurrent ? null : onReset,
          tooltip: atCurrent ? '已经在现在' : '回到现在',
          icon: const Icon(Icons.today_rounded),
          iconSize: AppTheme.iconSm,
          color: scheme.onSurfaceVariant,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 30, height: 32),
        ),
        // 标签末尾给一个向下的箭头，暗示「这段文字可以点开」。
        // 没有它，中间那串年月看起来就是纯文字。
        InkWell(
          key: const ValueKey<String>('analytics-period-pick'),
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          onTap: onPick,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(
              Icons.expand_more_rounded,
              size: AppTheme.iconSm,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 「月 / 年」两档胶囊。
class _SpanToggle extends StatelessWidget {
  const _SpanToggle({required this.current, required this.onSelect});

  final AnalyticsSpan current;
  final ValueChanged<AnalyticsSpan> onSelect;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.insetFill(scheme, darkAlpha: 0.4),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final AnalyticsSpan s in AnalyticsSpan.values)
            _SpanChip(
              label: s.label,
              selected: current == s,
              onTap: () => onSelect(s),
              chipKey: ValueKey<String>('analytics-span-' + s.value),
            ),
        ],
      ),
    );
  }
}

class _SpanChip extends StatelessWidget {
  const _SpanChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.chipKey,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Key chipKey;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: chipKey,
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppTheme.motionFast,
        curve: AppTheme.motionCurve,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color:
              selected ? AppTheme.chipSelectedFill(scheme) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected
                    ? AppTheme.chipSelectedInk(scheme)
                    : scheme.onSurfaceVariant,
              ),
        ),
      ),
    );
  }
}
