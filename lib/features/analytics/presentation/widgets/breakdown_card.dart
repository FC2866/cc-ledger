import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/category_tint.dart';
import '../../../../shared/widgets/donut_chart.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../domain/category_breakdown.dart';

/// 构成卡：一张环形图 + 一份图例 + 两排切换。
///
/// 【为什么首页与复盘共用同一个组件】两页的差别只有两处 —— 可选的
/// 时间尺度（首页周/月，复盘日/周/月/年）和边距。把版式写成两份，
/// 下一次调字号就得改两遍，而且两边会慢慢长歪（V15 那次就是这么来的）。
/// 数据由调用方算好传进来，这个组件不认识任何 provider。
///
/// 【为什么图例不放图里】环形图里写百分比需要引线，窄屏上引线会穿过
/// 别的扇区；而占比这种东西本来就该并排读 —— 图例是一列右对齐的数字，
/// 扫一眼就能排出名次。
class BreakdownCard extends StatelessWidget {
  const BreakdownCard({
    super.key,
    required this.result,
    required this.scales,
    required this.scale,
    required this.onScaleChange,
    required this.type,
    required this.onTypeChange,
    required this.keyPrefix,
    this.loading = false,
    this.selectedId,
    this.onSelect,
    this.onDrill,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 12),
    this.donutSize = 132,
  });

  /// 已算好的构成。loading 时可为 null。
  final BreakdownResult? result;

  /// 可切换的尺度。首页传 [BreakdownScale.week, BreakdownScale.month]。
  final List<BreakdownScale> scales;
  final BreakdownScale scale;
  final ValueChanged<BreakdownScale> onScaleChange;

  final TransactionType type;
  final ValueChanged<TransactionType> onTypeChange;

  /// key 前缀：'home-breakdown' / 'analytics-breakdown'。
  final String keyPrefix;

  final bool loading;

  /// 受控选中（点图例或点环都改它）。
  final String? selectedId;
  final ValueChanged<String?>? onSelect;

  /// 下钻：点图例行尾的箭头时回调。传 null 则图例不显示箭头。
  ///
  /// 【为什么和选中分成两个动作】点一行是「在图里强调这一瓣」，
  /// 是原地读；点箭头是「离开这张图去看流水」，是导航。合成一个手势，
  /// 用户想比较两瓣时会一不小心跳走，回来还得重新选。
  final ValueChanged<BreakdownSlice>? onDrill;

  final EdgeInsets margin;
  final double donutSize;

  static const List<BreakdownScale> homeScales = <BreakdownScale>[
    BreakdownScale.week,
    BreakdownScale.month,
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme typography = theme.textTheme;
    final BreakdownResult? data = result;
    final bool isEmpty = data == null || data.isEmpty;

    // 选中的那一瓣：找不到就当作没选（数据换窗口后旧 id 会失效）。
    BreakdownSlice? focused;
    if (data != null && selectedId != null) {
      for (final BreakdownSlice s in data.slices) {
        if (s.id == selectedId) {
          focused = s;
          break;
        }
      }
    }

    final String title = type == TransactionType.income ? '钱从哪来' : '钱花在哪';
    final String? windowLabel = data?.windowLabel;
    // 【为什么要一张调色板而不是逐个取色】分类色是按图标键散列出来的，
    // 5-6 个类里偶尔会有两个撞到相近色相 —— 图上就是两块连成一片的粉色，
    // 图例里却是两个名字。这里按顺序把撞色的往后挪，挪完的颜色同时喂给
    // 环和图例，保证「图上一瓣 = 图例一行」。
    final Map<String, Color> palette = _paletteOf(
      context,
      data?.slices ?? const <BreakdownSlice>[],
      scheme,
    );

    return Container(
      key: ValueKey<String>(keyPrefix),
      margin: margin,
      padding: AppTheme.cardPadding,
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      key: ValueKey<String>(keyPrefix + '-title'),
                      style: typography.titleMedium?.copyWith(
                        fontSize: AppTheme.fontSizeCardTitle,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (windowLabel != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        windowLabel,
                        key: ValueKey<String>(keyPrefix + '-window'),
                        style: typography.labelSmall?.copyWith(
                          fontSize: AppTheme.fontSizeLabel,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _TypeToggle(
                current: type,
                onSelect: onTypeChange,
                keyPrefix: keyPrefix,
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spaceTight),
          _ScaleBar(
            scales: scales,
            current: scale,
            onSelect: onScaleChange,
            keyPrefix: keyPrefix,
          ),
          const SizedBox(height: 12),
          // 【加载态】数据没到时不能直接落进「还没有支出」那句：
          // 那句话是结论，而这时只是还没算完。用一块同高的空槽占住版式，
          // 数据到位后卡片不会跳高。
          if (data == null && loading)
            Container(
              height: donutSize,
              alignment: Alignment.center,
              child: Text(
                '正在算…',
                key: ValueKey<String>(keyPrefix + '-loading'),
                style: typography.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else if (isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  type == TransactionType.income ? '这段时间还没有收入' : '这段时间还没有支出',
                  key: ValueKey<String>(keyPrefix + '-empty'),
                  style: typography.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                // 【V27 / B7】环图让位给图例。
                //
                // 原来环图死钉 132，右侧图例只剩「宽 - 132 - 14」。图例
                // 一行要装 色块 8 + 6 + 名称 + 6 + 占比 ~28 + 8 + 金额 ~62，
                // 固定开销约 118；卡片内宽 326 时留给名称的只剩 62px，
                // 12px 字号只够四个字 —— 「进货/材料」被截成「进…」，
                // 读者看到一个没有主语的省略号。
                //
                // 按可用宽度的 34% 给环图（326 → 111），名称区回到 82px
                // 上下，七个字装得下。下限 104 是为了别把环缩成纽扣：
                // 104 的环带 18 时直径仍是 104，中心还能放「合计 ￥2,975.50」。
                // 窄屏走上面的 Column，环图独占一行，不缩。
                final double donutSide = constraints.maxWidth < 300
                    ? donutSize
                    : (constraints.maxWidth * 0.34).clamp(104.0, donutSize);
                final Widget donut = DonutChart(
                  key: ValueKey<String>(keyPrefix + '-donut'),
                  slices: <DonutSlice>[
                    for (final BreakdownSlice s in data.slices)
                      DonutSlice(
                        key: s.id,
                        label: s.label,
                        value: s.amountCents,
                        color: palette[s.id] ?? _colorOf(context, s, scheme),
                      ),
                  ],
                  size: donutSide,
                  selectedKey: focused?.id,
                  centerTop: focused == null ? '合计' : focused.label,
                  centerMain: Money.formatCents(
                    focused?.amountCents ?? data.totalCents,
                  ),
                  centerBottom: focused == null
                      ? data.count.toString() + ' 笔'
                      : (focused.share * 100).toStringAsFixed(1) + '%',
                  onTapSlice: (DonutSlice? slice) => onSelect?.call(slice?.key),
                );
                final Widget legend = Column(
                  key: ValueKey<String>(keyPrefix + '-legend'),
                  children: <Widget>[
                    for (final BreakdownSlice s in data.slices)
                      _LegendRow(
                        slice: s,
                        color: palette[s.id] ?? _colorOf(context, s, scheme),
                        selected: focused?.id == s.id,
                        onTap: () => onSelect?.call(
                          focused?.id == s.id ? null : s.id,
                        ),
                        onDrill: onDrill == null ? null : () => onDrill!(s),
                        keyPrefix: keyPrefix,
                      ),
                  ],
                );
                // 窄屏（320）上一行放不下 132 的环 + 一列图例：
                // 图例最长的行是「餐饮 ￥1,280.00 62.1%」，加起来超过 200。
                if (constraints.maxWidth < 300) {
                  return Column(
                    children: <Widget>[
                      Center(child: donut),
                      const SizedBox(height: 10),
                      legend,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    donut,
                    const SizedBox(width: 14),
                    Expanded(child: legend),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  /// 每一瓣的颜色。
  ///
  /// 分类色走 [CategoryTint]（按图标散列），所以同一类在首页、复盘、
  /// 流水列表里永远是同一个颜色 —— 这是「这张图属于这个 App」的关键。
  /// 「其他」与「未分类」没有分类身份，用中性色，避免看起来像一个真类目。
  static Color _colorOf(
    BuildContext context,
    BreakdownSlice slice,
    ColorScheme scheme,
  ) {
    if (slice.isOther) return scheme.onSurfaceVariant.withValues(alpha: 0.45);
    if (slice.key == null) return scheme.outline.withValues(alpha: 0.7);
    return CategoryTint.foreground(context, slice.iconKey);
  }

  /// 相邻两瓣的色相至少差 [minHueGap] 度。
  ///
  /// 26 度是个折中：再小两块还是分不开，再大就轮到第三、第四块互相撞，
  /// 而 6 瓣 × 26 = 156 度，绕不满一圈，留得住分类原本的色相身份。
  static const int minHueGap = 26;

  /// 给一组扇区分色：尽量保留各分类自己的色相，撞色时往后挪。
  static Map<String, Color> _paletteOf(
    BuildContext context,
    List<BreakdownSlice> slices,
    ColorScheme scheme,
  ) {
    final Map<String, Color> out = <String, Color>{};
    final List<int> used = <int>[];
    for (final BreakdownSlice s in slices) {
      if (s.isOther || s.key == null) {
        out[s.id] = _colorOf(context, s, scheme);
        continue;
      }
      int hue = CategoryTint.hueOf(s.iconKey);
      if (hue < 0) {
        out[s.id] = _colorOf(context, s, scheme);
        continue;
      }
      // 最多绕两圈，保证一定能停下（6 瓣 × 26 度远小于 720）。
      for (int guard = 0; guard < 24; guard += 1) {
        final bool clash = used.any((int u) {
          final int raw = (u - hue).abs() % 360;
          return (raw < minHueGap || raw > 360 - minHueGap);
        });
        if (!clash) break;
        hue = (hue + minHueGap) % 360;
      }
      used.add(hue);
      out[s.id] = CategoryTint.foregroundOfHue(context, hue);
    }
    return out;
  }
}

/// 支出 / 收入两档。
///
/// 【为什么用文字而不是图标】两个图标（↑↓ 或 ± ）都要靠颜色区分方向，
/// 而颜色在深色模式下会被压暗；「支出」「收入」两个词没有歧义。
class _TypeToggle extends StatelessWidget {
  const _TypeToggle({
    required this.current,
    required this.onSelect,
    required this.keyPrefix,
  });

  final TransactionType current;
  final ValueChanged<TransactionType> onSelect;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.insetFill(scheme, darkAlpha: 0.4),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final TransactionType t in <TransactionType>[
            TransactionType.expense,
            TransactionType.income,
          ])
            _ToggleChip(
              label: t == TransactionType.income ? '收入' : '支出',
              selected: current == t,
              onTap: () => onSelect(t),
              chipKey: ValueKey<String>(
                keyPrefix +
                    '-type-' +
                    (t == TransactionType.income ? 'income' : 'expense'),
              ),
            ),
        ],
      ),
    );
  }
}

/// 时间尺度切换条（日 / 周 / 月 / 年）。
class _ScaleBar extends StatelessWidget {
  const _ScaleBar({
    required this.scales,
    required this.current,
    required this.onSelect,
    required this.keyPrefix,
  });

  final List<BreakdownScale> scales;
  final BreakdownScale current;
  final ValueChanged<BreakdownScale> onSelect;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      key: ValueKey<String>(keyPrefix + '-scale-bar'),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.insetFill(scheme, darkAlpha: 0.4),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Row(
        children: <Widget>[
          for (final BreakdownScale s in scales)
            Expanded(
              child: _ToggleChip(
                label: s.label,
                selected: current == s,
                onTap: () => onSelect(s),
                chipKey: ValueKey<String>(
                  keyPrefix + '-scale-' + s.value,
                ),
                expand: true,
              ),
            ),
        ],
      ),
    );
  }
}

/// 胶囊里的一格。
///
/// 【为什么自己写而不是 SegmentedButton】SegmentedButton 的内边距随
/// 文字长度变化，四档宽度不齐、切档时文字会横向抖（V12 那次踩过）。
/// 这里每一格等宽，选中态是主色实底，切换只动颜色不动布局。
class _ToggleChip extends StatelessWidget {
  const _ToggleChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.chipKey,
    this.expand = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Key chipKey;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: InkWell(
        key: chipKey,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionCurve,
          padding: EdgeInsets.symmetric(
            horizontal: expand ? 0 : 10,
            vertical: 5,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.chipSelectedFill(scheme)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 11,
              color: selected
                  ? AppTheme.chipSelectedInk(scheme)
                  : scheme.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// 图例的一行：色点 + 名称 + 占比 + 金额。
class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.slice,
    required this.color,
    required this.selected,
    required this.onTap,
    required this.keyPrefix,
    this.onDrill,
  });

  final BreakdownSlice slice;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final String keyPrefix;

  /// 行尾箭头：跳去看这一类的流水。null 表示这一行没有去处。
  final VoidCallback? onDrill;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme typography = theme.textTheme;
    return InkWell(
      key: ValueKey<String>(keyPrefix + '-legend-' + slice.id),
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppTheme.motionFast,
        curve: AppTheme.motionCurve,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                slice.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typography.bodySmall?.copyWith(
                  fontSize: 12,
                  color: selected ? scheme.onSurface : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              (slice.share * 100).toStringAsFixed(1) + '%',
              key: ValueKey<String>(
                keyPrefix + '-share-' + slice.id,
              ),
              style: typography.labelSmall?.copyWith(
                fontSize: 10,
                color: scheme.onSurfaceVariant,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              // 图例里「60.0%」和「60.00」并排，不标符号会被读成两个数字。
              '￥' + Money.formatCents(slice.amountCents),
              key: ValueKey<String>(
                keyPrefix + '-amount-' + slice.id,
              ),
              style: typography.labelMedium?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            if (onDrill != null) ...<Widget>[
              const SizedBox(width: 2),
              PressableScale(
                scale: AppTheme.pressScaleSmall,
                child: InkWell(
                  key: ValueKey<String>(
                    keyPrefix + '-drill-' + slice.id,
                  ),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                  onTap: onDrill,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: AppTheme.iconXs,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
