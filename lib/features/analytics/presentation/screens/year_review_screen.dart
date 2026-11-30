import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/skeleton_box.dart';
import '../../domain/analytics.dart';
import '../../domain/year_review.dart';
import '../providers/year_review_providers.dart';

/// 年度回顾（V14 / P3-1）。
///
/// 【为什么不并进复盘页】复盘页的月份步进器管的是「看哪一个月」，
/// 年度回顾管的是「看哪一年」，两个维度塞进一页会让步进器失去意义。
/// 单独一页、单独的年份步进器，翻年就是翻整页。
class YearReviewScreen extends ConsumerWidget {
  const YearReviewScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const YearReviewScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int year = ref.watch(yearReviewYearProvider);
    final AsyncValue<YearReview> review = ref.watch(yearReviewProvider);
    final int thisYear = DateTime.now().year;

    return Scaffold(
      key: const ValueKey<String>('year-review-screen'),
      appBar: const LedgerAppBar(title: '年度回顾', subtitle: '一整年的收支、高光与连续记账'),
      body: ListView(
        key: const ValueKey<String>('year-review-body'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          _YearStepper(
            year: year,
            canGoForward: year < thisYear,
            onPrev: () => ref.read(yearReviewYearProvider.notifier).shift(-1),
            onNext: () => ref.read(yearReviewYearProvider.notifier).shift(1),
            onReset: year == thisYear
                ? null
                : () => ref.read(yearReviewYearProvider.notifier).reset(),
          ),
          const SizedBox(height: AppTheme.spaceBlock),
          review.when(
            loading: () => const Column(
              children: <Widget>[
                SkeletonBox(height: 132, radius: AppTheme.radiusCard),
                SizedBox(height: AppTheme.spaceBlock),
                SkeletonChart(height: 168),
              ],
            ),
            error: (Object error, StackTrace _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Text(
                '年度回顾读取失败：' + error.toString(),
                textAlign: TextAlign.center,
              ),
            ),
            data: (YearReview data) {
              if (data.isEmpty) {
                return EmptyStateWidget(
                  key: const ValueKey<String>('year-review-empty'),
                  icon: Icons.calendar_month_outlined,
                  title: year.toString() + ' 年还没有流水',
                  hint: '换一年看看，或者先去记一笔。',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _TotalsCard(review: data),
                  const SizedBox(height: AppTheme.spaceSection),
                  const _SectionTitle('十二个月'),
                  _MonthBars(months: data.months),
                  const SizedBox(height: AppTheme.spaceSection),
                  const _SectionTitle('这一年'),
                  _HighlightsCard(review: data),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _YearStepper extends StatelessWidget {
  const _YearStepper({
    required this.year,
    required this.canGoForward,
    required this.onPrev,
    required this.onNext,
    required this.onReset,
  });

  final int year;
  final bool canGoForward;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        IconButton(
          key: const ValueKey<String>('year-review-prev'),
          tooltip: '上一年',
          onPressed: onPrev,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: GestureDetector(
            // 点标题回今年：翻到 2019 年之后，回今年的唯一办法就是
            // 一年一年点回来 —— 这一步要能一键完成。
            onTap: onReset,
            behavior: HitTestBehavior.opaque,
            child: Column(
              children: <Widget>[
                Text(
                  year.toString() + ' 年',
                  key: const ValueKey<String>('year-review-label'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                if (onReset != null)
                  Text(
                    '点这里回今年',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.6),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          key: const ValueKey<String>('year-review-next'),
          tooltip: '下一年',
          onPressed: canGoForward ? onNext : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.review});

  final YearReview review;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      key: const ValueKey<String>('year-review-totals'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '结余',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 4),
          MoneyText(
            review.netCents,
            key: const ValueKey<String>('year-review-net'),
            tone: MoneyTone.auto,
            sign: MoneySign.negativeOnly,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: _MiniStat(
                  label: '收入',
                  cents: review.totalIncomeCents,
                  tone: MoneyTone.income,
                  keyName: 'year-review-income',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MiniStat(
                  label: '支出',
                  cents: review.totalExpenseCents,
                  tone: MoneyTone.expense,
                  keyName: 'year-review-expense',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.cents,
    required this.tone,
    required this.keyName,
  });

  final String label;
  final int cents;
  final MoneyTone tone;
  final String keyName;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        MoneyText(
          cents,
          key: ValueKey<String>(keyName),
          tone: tone,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// 十二根柱子。
///
/// 【为什么不用折线】一年十二个点，折线在 320 屏上每段不到 20px，
/// 转折看不清；柱子还能顺便表达「这个月有没有记」。
class _MonthBars extends StatelessWidget {
  const _MonthBars({required this.months});

  final List<MonthPoint> months;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    var peak = 0;
    for (final MonthPoint m in months) {
      if (m.expenseCents > peak) peak = m.expenseCents;
    }
    final int ceiling = peak == 0 ? 1 : peak;

    return Container(
      key: const ValueKey<String>('year-review-bars'),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
      decoration: AppTheme.insetDecoration(scheme, darkAlpha: 0.3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          for (final MonthPoint m in months)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    // 柱高按全年最高月归一：比例尺一致，才能横向比大小。
                    SizedBox(
                      height: 96,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: m.expenseCents == 0
                              ? 2
                              : (m.expenseCents / ceiling * 96)
                                  .clamp(2.0, 96.0),
                          decoration: BoxDecoration(
                            color: m.expenseCents == 0
                                ? scheme.outlineVariant.withValues(alpha: 0.5)
                                : scheme.primary.withValues(
                                    alpha: m.expenseCents == peak ? 1 : 0.45,
                                  ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      m.month.toString(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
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

class _HighlightsCard extends StatelessWidget {
  const _HighlightsCard({required this.review});

  final YearReview review;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final MonthPoint? peakExpense = review.peakExpenseMonth;
    final MonthPoint? peakIncome = review.peakIncomeMonth;

    final List<Widget> rows = <Widget>[
      _HighlightRow(
        icon: Icons.event_available_outlined,
        label: '记了账的天数',
        value: review.daysRecorded.toString() + ' 天',
        keyName: 'year-review-days',
      ),
      _HighlightRow(
        icon: Icons.local_fire_department_outlined,
        label: '最长连着记',
        value: review.longestStreakDays.toString() + ' 天',
        keyName: 'year-review-streak',
      ),
      _HighlightRow(
        icon: Icons.calendar_view_month_outlined,
        label: '有流水的月份',
        value: review.activeMonths.toString() + ' 个月',
        keyName: 'year-review-active-months',
      ),
      _HighlightRow(
        icon: Icons.savings_outlined,
        label: '月均支出',
        value: '￥' + Money.formatCents(review.avgMonthlyExpenseCents),
        keyName: 'year-review-avg-expense',
      ),
    ];
    if (peakExpense != null) {
      rows.add(
        _HighlightRow(
          icon: Icons.trending_up_rounded,
          label: '花得最多的月',
          value: peakExpense.month.toString() +
              ' 月 · ￥' +
              Money.formatCents(peakExpense.expenseCents),
          keyName: 'year-review-peak-expense',
        ),
      );
    }
    if (peakIncome != null) {
      rows.add(
        _HighlightRow(
          icon: Icons.workspace_premium_outlined,
          label: '进账最多的月',
          value: peakIncome.month.toString() +
              ' 月 · ￥' +
              Money.formatCents(peakIncome.incomeCents),
          keyName: 'year-review-peak-income',
        ),
      );
    }
    if (review.topCategoryName != null) {
      rows.add(
        _HighlightRow(
          icon: Icons.category_outlined,
          label: '最花钱的一类',
          value: review.topCategoryName! +
              ' · ￥' +
              Money.formatCents(review.topCategoryCents),
          keyName: 'year-review-top-category',
        ),
      );
    }

    return Container(
      key: const ValueKey<String>('year-review-highlights'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < rows.length; i++) ...<Widget>[
            if (i > 0)
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class _HighlightRow extends StatelessWidget {
  const _HighlightRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.keyName,
  });

  final IconData icon;
  final String label;
  final String value;
  final String keyName;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      key: ValueKey<String>(keyName),
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 17, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, AppTheme.spaceTight),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}
