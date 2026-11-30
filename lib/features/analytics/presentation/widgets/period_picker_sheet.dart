import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';

/// 月份选择面板（V19）。
///
/// 【为什么不用 showDatePicker】它选的是「哪一天」，复盘页要的是「哪个月」，
/// 多出来的日历格子既占地方又容易点错日。而且未来日期需要按天禁用，
/// 这里只需要按月禁用 —— 自己画一屏 12 格更小、更准。
Future<DateTime?> showMonthPickerSheet(
  BuildContext context, {
  required DateTime current,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    // 【按内容撑高】默认弹窗最高只到屏高的 9/16，12 个月的格子一放进去
    // 就在小屏（尤其测试视口的 600）上溢出。这里让内容自己决定高度，
    // 真放不下时格子区内部自己滚。
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceCard(Theme.of(context).brightness),
    builder: (BuildContext ctx) => _MonthPickerBody(initial: current),
  );
}

/// 年份选择面板（V19）。
Future<int?> showYearPickerSheet(
  BuildContext context, {
  required int current,
}) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceCard(Theme.of(context).brightness),
    builder: (BuildContext ctx) => _YearPickerBody(initial: current),
  );
}

class _MonthPickerBody extends StatefulWidget {
  const _MonthPickerBody({required this.initial});

  final DateTime initial;

  @override
  State<_MonthPickerBody> createState() => _MonthPickerBodyState();
}

class _MonthPickerBodyState extends State<_MonthPickerBody> {
  late int _year = widget.initial.year;

  bool _allowed(int month) {
    final DateTime now = DateTime.now();
    // 只能选过去：当月之后的那几个月留着是空的，能点只会让人白点一次。
    return !DateTime(_year, month).isAfter(DateTime(now.year, now.month));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int nowYear = DateTime.now().year;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  key: const ValueKey<String>('month-picker-prev'),
                  icon: const Icon(Icons.chevron_left_rounded),
                  tooltip: '上一年',
                  onPressed:
                      _year <= 1970 ? null : () => setState(() => _year -= 1),
                ),
                Expanded(
                  child: Text(
                    _year.toString() + ' 年',
                    key: const ValueKey<String>('month-picker-year'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('month-picker-next'),
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: '下一年',
                  onPressed: _year >= nowYear
                      ? null
                      : () => setState(() => _year += 1),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Flexible + 默认可滚：屏幕放得下时贴底（shrinkWrap），放不下时
            // 格子区自己滚，而不是整块 RenderFlex 溢出 —— 溢出在真机上
            // 表现成灰黄条纹，12 个格子里最后一行直接被裁掉。
            Flexible(
              child: GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                childAspectRatio: 2.1,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: <Widget>[
                  for (int m = 1; m <= 12; m++)
                    _MonthCell(
                      month: m,
                      year: _year,
                      selected: _year == widget.initial.year &&
                          m == widget.initial.month,
                      enabled: _allowed(m),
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

class _MonthCell extends StatelessWidget {
  const _MonthCell({
    required this.month,
    required this.year,
    required this.selected,
    required this.enabled,
  });

  final int month;
  final int year;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return InkWell(
      key: ValueKey<String>(
          'month-picker-' + year.toString() + '-' + month.toString()),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: enabled
          ? () => Navigator.of(context).pop(DateTime(year, month))
          : null,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.chipSelectedFill(scheme)
              : AppTheme.insetFill(scheme),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
        ),
        child: Text(
          month.toString() + ' 月',
          style: text.labelLarge?.copyWith(
            color: !enabled
                ? scheme.onSurfaceVariant.withValues(alpha: 0.35)
                : selected
                    ? AppTheme.chipSelectedInk(scheme)
                    : scheme.onSurface,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _YearPickerBody extends StatefulWidget {
  const _YearPickerBody({required this.initial});

  final int initial;

  @override
  State<_YearPickerBody> createState() => _YearPickerBodyState();
}

class _YearPickerBodyState extends State<_YearPickerBody> {
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int nowYear = DateTime.now().year;
    final List<int> years = <int>[
      for (int y = nowYear; y >= 1970; y--) y,
    ];
    return SafeArea(
      child: SizedBox(
        height: 380,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          itemCount: years.length,
          itemBuilder: (BuildContext ctx, int i) {
            final int y = years[i];
            final bool selected = y == widget.initial;
            return ListTile(
              key: ValueKey<String>('year-picker-' + y.toString()),
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusField),
              ),
              tileColor: selected
                  ? theme.colorScheme.primary.withValues(alpha: 0.16)
                  : null,
              title: Text(
                y.toString() + ' 年',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
              ),
              trailing: y == nowYear
                  ? Text(
                      '今年',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  : null,
              onTap: () => Navigator.of(context).pop(y),
            );
          },
        ),
      ),
    );
  }
}
