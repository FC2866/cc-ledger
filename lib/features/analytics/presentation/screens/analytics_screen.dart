import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/utils/category_tint.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/ledger_progress_bar.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../../shared/widgets/page_header.dart';
import '../../../../shared/widgets/skeleton_box.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/domain/transaction_filter.dart';
import '../../../transactions/presentation/providers/filter_providers.dart';
import '../../../transactions/presentation/screens/transaction_list_screen.dart';
import '../../domain/analytics.dart';
import '../../domain/analytics_ranking.dart';
import '../../domain/analytics_chart_style.dart';
import '../../domain/analytics_span.dart';
import '../../domain/category_breakdown.dart';
import '../providers/analytics_providers.dart';
import '../breakdown_navigation.dart';
import '../providers/breakdown_providers.dart';
import 'year_review_screen.dart';
import '../widgets/asset_snapshot_card.dart';
import '../widgets/breakdown_card.dart';
import '../widgets/month_compare_grid.dart';
import '../widgets/month_heatmap.dart';
import '../widgets/period_header.dart';
import '../widgets/period_picker_sheet.dart';
import '../widgets/trend_chart.dart';

/// 复盘页（指令 22 四①）：月度收支趋势 + 分类支出排行 + 本月 vs 上月。
///
/// 三块自上而下按「先看整体、再看结构、最后看变化」排：
/// 趋势图回答「这半年我在往哪走」，排行回答「钱花在哪」，
/// 对比回答「这个月比上个月好在哪」。
class AnalyticsScreen extends ConsumerWidget {
  const AnalyticsScreen({super.key, this.embedded = false});

  /// 是否作为 [HomeShell] 的一个 tab 显示（V15）。
  ///
  /// 嵌进去时不要 AppBar：页头换成 34 号大标题 + 副标题，年度回顾入口
  /// 挪到页头右侧。单独 push（从概览卡、从抽屉）时保持原样。
  final bool embedded;

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const AnalyticsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DateTime month = ref.watch(analyticsMonthProvider);
    // 【V19】整页的口径。页头那组「月 / 年」写的就是它，往下所有区块
    // （趋势、构成、对比、排行）都按它取窗口 —— 一处切换，全页同步。
    final AnalyticsSpan span = ref.watch(analyticsSpanProvider);
    final AsyncValue<List<MonthPoint>> trend = ref.watch(monthlyTrendProvider);
    final AsyncValue<MonthComparison> compare =
        ref.watch(monthComparisonProvider);
    // V9 一：排行改为按维度切分。旧的 categoryRankingProvider 仍在
    // （分类饼图等别处要用它的 share/count），页面这里走通用切片。
    final AsyncValue<List<RankSlice>> ranking =
        ref.watch(rankingSlicesProvider);
    final RankingDimension dimension = ref.watch(rankingDimensionProvider);
    final AsyncValue<List<DaySpendPoint>> daily = ref.watch(dailySpendProvider);
    // 【页内分段（V14 / P0-3）】五段内容原来一路滚到底：想看一眼排行要
    // 滑三次，滑到底又忘了上面的对比说了什么。分段把「看走向 / 看结构 /
    // 看排名」拆开，每段自己滚，切换成本是一次点击。
    //
    // 不拆成三个页面：它们共用同一个月份，拆页就得在三个页面之间传月份、
    // 各放一个步进器，翻一次月要点三次。
    final AnalyticsSegment segment = ref.watch(analyticsSegmentProvider);
    // 【V18 构成卡】日 / 周 / 月 / 年四档都在这一张卡里，放「总览」段。
    // 不放「明细」段：明细段回答的是「这个月每天怎么花的」，尺度是月；
    // 把日与年塞进去，会让那一段的两个时间口径打架。
    final BreakdownScale breakdownScale =
        ref.watch(analyticsBreakdownScaleProvider);
    final TransactionType breakdownType =
        ref.watch(analyticsBreakdownTypeProvider);
    // 【V20】趋势图画法。放 provider 而不是图自己的 State：切年口径时
    // 外层 when 会换一棵子树，图内部状态会跟着丢。
    final AnalyticsChartStyle chartStyle =
        ref.watch(analyticsChartStyleProvider);
    final AsyncValue<BreakdownResult> breakdown =
        ref.watch(analyticsBreakdownProvider);

    // 【V31 / 流水并进复盘】页头与分段控件抽成局部变量：新的 ledger 段要
    // 整块铺满下半屏，不能走 ListView（流水页自己带月份条和批量操作，塞进
    // ListView 就是列表套列表，内层滚动和外层抢手势），只能在 Column 里
    // 重新拼一次。抽成变量而不是复制一份 —— 两处各写一遍 PageHeader，
    // 将来改副标题就必定漏一处。
    final Widget? header = embedded
        ? Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 0, 14),
            child: PageHeader(
              title: '复盘',
              subtitle: '钱花在哪了，和上个月比',
              actions: <Widget>[
                HeaderIconButton(
                  icon: Icons.calendar_month_outlined,
                  tooltip: '年度回顾',
                  buttonKey: const ValueKey<String>('analytics-year-review'),
                  onPressed: () => YearReviewScreen.push(context),
                ),
              ],
            ),
          )
        : null;

    final Widget segmentBar = Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
      child: SegmentedButton<AnalyticsSegment>(
        key: const ValueKey<String>('analytics-segment'),
        showSelectedIcon: false,
        segments: <ButtonSegment<AnalyticsSegment>>[
          for (final AnalyticsSegment s in AnalyticsSegment.values)
            ButtonSegment<AnalyticsSegment>(
              value: s,
              // key 挂在 label 上：ButtonSegment 本身不收 key，
              // 而测试要点的是「那一段的按钮」，不是屏幕上的同名字。
              label: Text(
                s.label,
                key: ValueKey<String>('analytics-segment-' + s.value),
              ),
            ),
        ],
        selected: <AnalyticsSegment>{segment},
        onSelectionChanged: (Set<AnalyticsSegment> next) {
          // 【V53】离开流水段就把批量态收掉：批量条、全选按钮、被收起的
          // 悬浮底栏都只属于那一段，切走之后不该继续挂在别的段上。
          if (ref.read(batchModeProvider)) {
            ref.read(batchModeProvider.notifier).exit();
          }
          ref.read(analyticsSegmentProvider.notifier).select(next.first);
          // 切段后回到顶部：各段高度差得远，停在原来那个 offset 上
          // 会落在新段的中段甚至底部，看起来像「切过去是空的」。
          final ScrollController? controller =
              PrimaryScrollController.maybeOf(context);
          if (controller != null && controller.hasClients) {
            // 【V27】原来是 jumpTo(0)：切段瞬间位置硬跳到顶，配合整段
            // 重建就是一次「闪 + 崩」。现在用 200ms 补过去，读到的是
            // 「页面回到上面」，而不是「画面被换掉」。
            controller.animateTo(
              0,
              duration: AppTheme.motionBase,
              curve: AppTheme.motionCurve,
            );
          }
        },
      ),
    );

    return Scaffold(
      key: embedded ? const ValueKey<String>('analytics-screen') : null,
      // 【步进器挪进正文（C3）】原先三个控件塞在 AppBar 的 actions 里：
      // 两个默认 48 的 IconButton 吃掉 96px，320 窄屏上「2026 年 12 月」
      // 正好放不下；而且它被挤在标题右边，读起来像标题的一部分。
      // 挪到正文顶部后，它和下面那张趋势图左对齐 —— 本来就是在给图选月份。
      // 【V15】嵌进壳里时不要 AppBar：标题交给 ListView 首项那个 34 号
      // PageHeader，它会跟着内容一起滚走 —— 复盘页本来就是「往下读」的
      // 一屏，标题占着 56 高不动是浪费。
      // 【V16】非嵌壳时也用 LedgerAppBar：34 号大标题 + 13 号副标题，
      // 和首页、和 18 个二级页同一套页头。原先这里是 Material AppBar 的
      // 22 号小标题，从 tab 页 push 进来像是换了个 App。
      appBar: embedded
          ? null
          : LedgerAppBar(
              title: '复盘',
              subtitle: '钱花在哪了，和上个月比',
              actions: <Widget>[
                // 【年度回顾入口（V14 / P3-1）】放右上角而不是正文里再插一段：
                // 它是「换一个时间尺度看」，和本页的月度维度是并列关系，
                // 塞进正文会让人以为它是本月数据的一部分。
                HeaderIconButton(
                  icon: Icons.calendar_month_outlined,
                  tooltip: '年度回顾',
                  buttonKey: const ValueKey<String>('analytics-year-review'),
                  onPressed: () => YearReviewScreen.push(context),
                ),
              ],
            ),
      // 【V31】ledger 段不进 ListView：流水页自带月份条、筛选条、批量操作，
      // 需要一个「自己滚」的整块区域。塞进复盘这个 ListView 就是列表套列表，
      // 内层滚动和外层抢手势，滑到一半会突然换手。
      body: segment == AnalyticsSegment.ledger
          ? _ledgerBody(context, ref, segmentBar, header, month, span)
          : ListView(
              key: const ValueKey<String>('analytics-body'),
              padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  embedded
                      ? 96 + MediaQuery.viewPaddingOf(context).bottom
                      : 32),
              children: <Widget>[
                // ListView 已经有 16 的左内边距，PageHeader 自己再留 4 —— 合计
                // 20，和首页页头对齐。
                if (header != null) header,
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 10),
                  // 【V19】原来这里只有月份步进器。现在最左边多一组「月 / 年」：
                  // 用户说的"左上角可以选择是查看月还是年"落在这里 —— 页头选中什么，
                  // 下面整页（趋势、构成、对比、排行）就跟着看那一段。
                  child: PeriodHeader(
                    span: span,
                    month: month,
                    onSpanChange: (AnalyticsSpan next) =>
                        ref.read(analyticsSpanProvider.notifier).select(next),
                    onPick: () => _pickPeriod(context, ref, span, month),
                    onPrev: () =>
                        ref.read(analyticsMonthProvider.notifier).shift(-1),
                    onNext: () =>
                        ref.read(analyticsMonthProvider.notifier).shift(1),
                    onReset: () => ref
                        .read(analyticsMonthProvider.notifier)
                        .resetToToday(),
                    // 只能看过去：已经在本月/今年时，往后那颗箭头是死路。
                    nextEnabled: !_atCurrentPeriod(month, span),
                    // 【V22 / L16】「回到现在」不再按需出现，改成常驻置灰。
                    atCurrent: _atCurrentPeriod(month, span),
                    prevKey: const ValueKey<String>('analytics-prev-month'),
                    labelKey: const ValueKey<String>('analytics-month-label'),
                    nextKey: const ValueKey<String>('analytics-next-month'),
                  ),
                ),
                // 各段切换贴在步进器下面：它管的是「下面这一屏放什么」，
                // 位置必须在内容之上、月份之下 —— 换段不换月，换月不换段。
                segmentBar,
                if (segment == AnalyticsSegment.overview) ...<Widget>[
                  _SegmentBody(
                    segmentKey: 'overview',
                    children: <Widget>[
                      // 【资产快照（V20 / I2）】放在最前面 —— 趋势、构成、对比、排行
                      // 说的都是「这段时间钱怎么动」，只有这一段回答「折腾完还剩多少」。
                      // 先给存量，再讲流量，读者才有参照系：一个月花 8000 是多还是少，
                      // 取决于手上原本有多少。
                      AssetSnapshotCard(
                        // 本期收支直接复用对比卡已经算好的 current：它和下面那张
                        // 「本月 vs 上月」是同一个窗口，自己再查一遍库会多两次 IO，
                        // 还可能因为查询时刻不同而和下面差一笔。
                        period: compare.valueOrNull?.current,
                        periodLabel: span == AnalyticsSpan.year
                            ? month.year.toString() + ' 年'
                            : '本月',
                      ),
                      const SizedBox(height: AppTheme.spaceSection),
                      // 【只统计到哪天（V14 / P1-3）】趋势图会给没有流水的月份补 0 点
                      // （不补的话折线会跨过空月连过去，那是撒谎）。可读者看到一排空柱，
                      // 第一反应是「数据丢了」，而不是「这些月份还没到」。
                      // 在当前月及之后的柱位上加一句说明，把「空」和「没有」区分开。
                      _SectionTitle(
                        // 【V19】年口径下图里是 1–12 月，标题不能再写「最近 6 个月」。
                        span == AnalyticsSpan.year
                            ? month.year.toString() + ' 年每个月'
                            : '最近 $kTrendMonths 个月',
                        trailing: _trendCutoffLabel(month, span),
                      ),
                      // 槽色走 insetDecoration：原来那句 surfaceContainerHighest + α0.3
                      // 深色下比页面亮、浅色下比页面暗，同一段代码两种模式语义相反；
                      // 描边也只有浅色该有。
                      Container(
                        padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                        decoration: AppTheme.insetDecoration(
                          Theme.of(context).colorScheme,
                          darkAlpha: 0.3,
                        ),
                        // 【加载占位（B3）】原先是一个转圈居中，加载期间整块是空的，
                        // 数据到位后卡片高度会跳。骨架按真实版式铺好，位置先占住。
                        // 【换月不再闪（V27）】skipLoadingOnReload 是这一串 .when 的
                        // 共同开关：重算期间 AsyncValue 仍留着上一份 valueOrNull，
                        // 于是画面继续画旧数据，算完直接换新值 —— 中间不再插一段
                        // 骨架。首帧真的没数据时才落骨架（那条路径没变）。
                        child: trend.when(
                          skipLoadingOnReload: true,
                          loading: () => const SkeletonChart(height: 180),
                          error: (Object error, StackTrace _) => SizedBox(
                            height: 180,
                            child: Center(
                                child: Text('趋势读取失败：' + error.toString())),
                          ),
                          // 【点柱切月（D1）】图上选中的月份由 analyticsMonthProvider 决定：
                          // 点柱 → 切月 → 下面的对比卡、排行、逐月对比一起变，整页成了
                          // 一个可探索的面板。反过来翻月箭头也会把高亮挪到新月份，
                          // 两边始终同一个真相。
                          data: (List<MonthPoint> points) => TrendChart(
                            key:
                                const ValueKey<String>('analytics-trend-chart'),
                            points: points,
                            style: chartStyle,
                            onStyleChange: (AnalyticsChartStyle next) => ref
                                .read(analyticsChartStyleProvider.notifier)
                                .select(next),
                            selectedMonth: month.month,
                            onMonthTap: (MonthPoint? p) => p == null
                                // 取消选中：退回本月，和图上「没有高亮」保持一致。
                                ? ref
                                    .read(analyticsMonthProvider.notifier)
                                    .resetToToday()
                                : ref
                                    .read(analyticsMonthProvider.notifier)
                                    .setMonth(
                                      DateTime(p.year, p.month),
                                    ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppTheme.spaceSection),
                      // 【V18】构成卡插在趋势图与对比卡之间：趋势回答「这半年在往
                      // 哪走」，构成回答「这个月具体花在哪」，对比回答「比上个月
                      // 好在哪」—— 从「走向」到「结构」再到「变化」，逐级收窄。
                      BreakdownCard(
                        key: const ValueKey<String>('analytics-breakdown-card'),
                        result: breakdown.valueOrNull,
                        loading: breakdown.isLoading,
                        // 【V19】从四档收到两档，而且不再是卡片自己的状态：
                        // 页头选了年就只给年扇区。卡片上这排胶囊点一下也只是在
                        // 月/年之间跳，跳完页头那组开关跟着变 —— 全页只有一个口径。
                        scales: const <BreakdownScale>[
                          BreakdownScale.month,
                          BreakdownScale.year,
                        ],
                        scale: breakdownScale,
                        onScaleChange: (BreakdownScale next) => ref
                            .read(analyticsSpanProvider.notifier)
                            .select(next == BreakdownScale.year
                                ? AnalyticsSpan.year
                                : AnalyticsSpan.month),
                        type: breakdownType,
                        onTypeChange: (TransactionType next) => ref
                            .read(analyticsBreakdownTypeProvider.notifier)
                            .select(next),
                        keyPrefix: 'analytics-breakdown',
                        margin: EdgeInsets.zero,
                        donutSize: 140,
                        onDrill: (BreakdownSlice slice) {
                          final BreakdownResult? data = breakdown.valueOrNull;
                          if (data == null) return;
                          breakdownDrillOf(context, ref, data, slice)?.call();
                        },
                      ),
                      const SizedBox(height: AppTheme.spaceSection),
                      _SectionTitle(
                        span == AnalyticsSpan.year ? '今年 vs 去年' : '本月 vs 上月',
                      ),
                      compare.when(
                        skipLoadingOnReload: true,
                        loading: () => const SkeletonCompareCard(height: 96),
                        error: (Object error, StackTrace _) =>
                            Text('对比读取失败：' + error.toString()),
                        data: (MonthComparison c) =>
                            _CompareCard(comparison: c),
                      ),
                    ],
                  ),
                ],
                if (segment == AnalyticsSegment.detail) ...<Widget>[
                  _SegmentBody(
                    segmentKey: 'detail',
                    children: <Widget>[
                      // 【V52】段首不再垫 spaceSection：分段控件下方留 22 号
                      // 空白，会让「明细」比「总览」低一截，四个页签来回切
                      // 内容会上下跳。四个段的首行现在都贴着分段控件。
                      // 【月度热力图（D4）】插在对比卡之后、排行之前：
                      // 对比回答「这个月整体比上个月怎么样」，热力图回答「这一个月里
                      // 钱是匀着花还是挤在某几天」，再往下才是「花在哪几类」。
                      // 从粗到细三级，位置换了读者就得重新建立上下文。
                      // 【V19】日热力图只在月口径下有意义：一整年的 365 格既看不清
                      // 也无从比较。年口径下这一段直接给逐月，读者要的是「哪几个月
                      // 花得多」，不是「1 月 17 号那天」。
                      if (span == AnalyticsSpan.month) ...<Widget>[
                        const _SectionTitle('这个月每天'),
                        daily.when(
                          skipLoadingOnReload: true,
                          loading: () => const SkeletonChart(height: 150),
                          error: (Object error, StackTrace _) =>
                              Text('每日支出读取失败：' + error.toString()),
                          data: (List<DaySpendPoint> points) => MonthHeatmap(
                            year: month.year,
                            month: month.month,
                            points: points,
                          ),
                        ),
                        const SizedBox(height: AppTheme.spaceSection),
                      ],
                      // 逐月对比并进「明细」段：它和热力图回答的是同一类问题
                      // （这几个月/这一个月具体怎么花的），跟排行不是一路。
                      const _SectionTitle('逐月对比'),
                      trend.when(
                        skipLoadingOnReload: true,
                        loading: () => const SkeletonMonthGrid(height: 96),
                        error: (Object error, StackTrace _) =>
                            Text('对比读取失败：' + error.toString()),
                        data: (List<MonthPoint> points) =>
                            MonthCompareGrid(points: points),
                      ),
                    ],
                  ),
                ],
                if (segment == AnalyticsSegment.ranking) ...<Widget>[
                  _SegmentBody(
                    segmentKey: 'ranking',
                    children: <Widget>[
                      // 【V52】同上：段首不垫空白，与「总览」的首行对齐。
                      const _SectionTitle('支出排行'),
                      // 【维度切换（V9 一）】四个维度共用同一套「金额降序 + 占比条」。
                      // 切换控件贴在标题下方而不是塞进标题行：标题行右侧已经要放
                      // 单位与占比，再塞四个胶囊在 320 窄屏上会被压成两行字。
                      _DimensionBar(
                        current: dimension,
                        onSelect: (RankingDimension next) => ref
                            .read(rankingDimensionProvider.notifier)
                            .select(next),
                      ),
                      const SizedBox(height: 10),
                      ranking.when(
                        skipLoadingOnReload: true,
                        loading: () => const SkeletonRanking(height: 96),
                        error: (Object error, StackTrace _) =>
                            Text('排行读取失败：' + error.toString()),
                        data: (List<RankSlice> slices) {
                          if (slices.isEmpty) {
                            return EmptyStateWidget(
                              key: const ValueKey<String>(
                                  'analytics-ranking-empty'),
                              icon: Icons.pie_chart_outline_rounded,
                              title: span == AnalyticsSpan.year
                                  ? '这一年还没有支出'
                                  : '这个月还没有支出',
                              hint: _emptyHintOf(dimension),
                              compact: true,
                            );
                          }
                          return Column(
                            // key 带上维度：切换时整块重建，行内「聚焦」态不会
                            // 跟着同名 key 漂到另一个维度的那一行上。
                            key: const ValueKey<String>('analytics-ranking'),
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              for (int i = 0; i < slices.length; i++)
                                _RankRow(
                                  key: ValueKey<String>(
                                    'rank-' +
                                        dimension.value +
                                        '-' +
                                        slices[i].id,
                                  ),
                                  index: i,
                                  slice: slices[i],
                                  dimension: dimension,
                                  // 【点进明细（V12 批 1）】只有能落到 TransactionFilter
                                  // 的维度才给回调；标签维度在 V12 有了 tagIds，也接上了。
                                  // 返回 null 表示「这一行点了没地方去」（未分类 / 未归属
                                  // 这种 key 为空的切片），那种情况保持原来的本页聚焦。
                                  onOpen: _openTargetOf(context, ref, slices[i],
                                      dimension, month, span),
                                ),
                              if (dimension.doubleCounts)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(4, 6, 4, 0),
                                  child: Text(
                                    '一笔支出可能挂了多个标签，各标签都会认领这笔钱，'
                                    '所以上面几行加起来会超过本月总支出。',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  /// 「流水」段（V31）。
  ///
  /// 【为什么它不走 ListView】流水页自带月份条、筛选条、批量操作条，它需要
  /// 一整块「自己滚」的区域。塞进复盘那个 ListView 就是列表套列表：内层
  /// 滑到头会把手势交回外层，滚到一半换手是最难受的一种卡。所以这一段
  /// 直接铺满剩余高度，滚动权只归流水页自己。
  ///
  /// 【为什么还要复盘的页头】切段时如果最上面那块整个换掉，读者会以为
  /// 跳到了另一个页面。页头 + 分段控件留在原处不动，只有下面的内容换，
  /// 才读得出「同一页里的另一段」。
  Widget _ledgerBody(
    BuildContext context,
    WidgetRef ref,
    Widget segmentBar,
    Widget? header,
    DateTime month,
    AnalyticsSpan span,
  ) {
    // 【V53 为什么这一段现在也要页头与月份条】
    //
    // 改之前这里只有「分段控件 + 流水页」：另外三段都是「页头 → 月/年胶囊
    // + 月份步进器 → 分段控件 → 内容」，只有流水这一格缺了第二行，而且
    // 月份口径从「2026 年 12 月」突然变成流水页自己的「全部时间」——
    // 同一页里两个时间口径打架，切过去像被硬塞进另一页。
    //
    // 现在四段共用同一套头：页头、月/年胶囊、分段控件留在原地不动，
    // 只有下面的内容换。流水段的时间口径由上面那条步进器给，流水页
    // 自己那条月份条收成一行合计（不再重复报月份）。
    final (int startMs, int endMs) = _periodRange(month, span);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 与另外三段的 ListView 同一个 16 内边距：切段时控件不会横向跳。
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (header != null) header,
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 10),
                child: PeriodHeader(
                  span: span,
                  month: month,
                  onSpanChange: (AnalyticsSpan next) =>
                      ref.read(analyticsSpanProvider.notifier).select(next),
                  onPick: () => _pickPeriod(context, ref, span, month),
                  onPrev: () =>
                      ref.read(analyticsMonthProvider.notifier).shift(-1),
                  onNext: () =>
                      ref.read(analyticsMonthProvider.notifier).shift(1),
                  onReset: () =>
                      ref.read(analyticsMonthProvider.notifier).resetToToday(),
                  nextEnabled: !_atCurrentPeriod(month, span),
                  atCurrent: _atCurrentPeriod(month, span),
                  prevKey: const ValueKey<String>('analytics-prev-month'),
                  labelKey: const ValueKey<String>('analytics-month-label'),
                  nextKey: const ValueKey<String>('analytics-next-month'),
                ),
              ),
              segmentBar,
            ],
          ),
        ),
        Expanded(
          child: TransactionListScreen(
            embedded: true,
            linkedStartMs: startMs,
            linkedEndMs: endMs,
          ),
        ),
      ],
    );
  }
}

/// 趋势图的「只统计到 X 月 X 日」。
///
/// 【只在看当月时给】看历史月份时那些空柱是真的空（那个月就是没花钱），
/// 加这句反而误导。只有当月才有「后面还没发生」这件事。
String? _trendCutoffLabel(DateTime month, AnalyticsSpan span) {
  final DateTime now = DateTime.now();
  if (span == AnalyticsSpan.year) {
    // 今年只排到当月，后面那几根是「还没到」，同样要说清。
    if (month.year != now.year) return null;
    return '只统计到 ' + now.month.toString() + ' 月';
  }
  if (month.year != now.year || month.month != now.month) return null;
  return '只统计到 ' + now.month.toString() + ' 月 ' + now.day.toString() + ' 日';
}

/// 复盘页三段之一的外壳。
///
/// 【为什么要有这一层（V27）】三块内容原本是 `if (segment == …) ...<Widget>[`
/// 直接摊在 ListView 里：切换段 = 旧列表项消失、新列表项出现，中间没有任何
/// 过渡，观感就是「闪一下」。包一层按 `segmentKey` 换 key 的 [EntryFade]，
/// 切换变成一次 200ms 的淡入上浮 —— 这也是全项目其它列表项用的同一套节奏。
///
/// 【为什么不留旧内容做交叉淡出】三段的高度差得远（概览一屏半、排行半屏），
/// 交叉淡出会让 ListView 在两份高度之间反复算滚动位置，比闪还难看。
/// 单向淡入 + 立刻回到顶部（调用方 animateTo）已经够表达「换了一屏」。
class _SegmentBody extends StatelessWidget {
  const _SegmentBody({required this.segmentKey, required this.children});

  final String segmentKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return EntryFade(
      key: ValueKey<String>('analytics-segment-body-' + segmentKey),
      index: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});

  final String text;

  /// 右侧的补充说明（V14）。目前只有趋势图用：「只统计到 12 月 2 日」。
  /// 放在标题行而不是图里 —— 图里那块地方是柱子，任何文字都会压住数据。
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 【段标题升级（V6）】原来 labelSmall + onSurfaceVariant：颜色最淡、
    // 字号最小，标题比正文还弱，读起来像正文上方的一行注释。段标题要
    // 先把「这一段开始了」立住，再谈内容 —— 所以提一档字重与字号，
    // 颜色仍留在次要色（它不是正文，不该抢）。
    // 【V13 退后】以前 labelMedium + w600 + 正字距 0.6，三重强调叠在一起，
    // 段标题比正文还抢。段标题的职责只是「这里换话题了」，靠小 + 淡就够 ——
    // 加粗和字距都撤掉，页面的第一眼才会落在数字上。
    final TextStyle? style = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.85),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, AppTheme.spaceTight),
      child: trailing == null
          ? Text(text, style: style)
          : Row(
              children: <Widget>[
                Expanded(child: Text(text, style: style)),
                // 说明比标题更轻一档：它是注解，不是并列的第二个标题。
                Text(
                  trailing!,
                  key: const ValueKey<String>('analytics-section-note'),
                  style: style?.copyWith(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
    );
  }
}

class _CompareCard extends StatelessWidget {
  const _CompareCard({required this.comparison});

  final MonthComparison comparison;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final MonthPoint cur = comparison.current;
    final MonthPoint prev = comparison.previous;

    return Container(
      key: const ValueKey<String>('analytics-compare-card'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      // 原来这里是「surface 底色 + 1px outlineVariant 描边」。深色主题下
      // surface 和页面底几乎同色，全靠那圈描边把卡片框出来，于是卡片看起来
      // 像一张表格边框。改成比页面亮一级的色阶（和首页摘要卡、项目卡同一套
      // 分层规则），不描边也看得出是独立一块。
      decoration: AppTheme.panelDecoration(
        scheme,
        radius: AppTheme.radiusField,
      ),
      // 【为什么改成三格栅格】
      // 原来是一行一条指标：左边 44 宽的标签、中间金额、右边「上月 X」和
      // 百分比挤在同一条水平线上。三个指标竖着堆，卡片很高，但每条只用掉
      // 一行的高度，信息密度极低；而且「上月」和「涨跌」在右端抢宽度，
      // 320 宽屏上百分比会被 ellipsis 截掉。
      // 现在一卡横切三格，每格自带「标签 / 本月金额 / 涨跌 / 上月」四层，
      // 高度不变，三件事一眼并排对比 —— 对比本来就是并排看最省事。
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: _CompareCell(
                label: '收入',
                current: cur.incomeCents,
                previous: prev.incomeCents,
                rate: comparison.incomeRate,
                keyName: 'analytics-compare-income',
              ),
            ),
            _CompareGap(scheme: scheme),
            Expanded(
              child: _CompareCell(
                label: '支出',
                current: cur.expenseCents,
                previous: prev.expenseCents,
                rate: comparison.expenseRate,
                keyName: 'analytics-compare-expense',
                // 支出涨了是坏消息，颜色要反过来：increase 用红。
                invert: true,
              ),
            ),
            _CompareGap(scheme: scheme),
            Expanded(
              child: _CompareCell(
                label: '结余',
                current: cur.netCents,
                previous: prev.netCents,
                rate: null,
                keyName: 'analytics-compare-net',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompareCell extends StatelessWidget {
  const _CompareCell({
    required this.label,
    required this.current,
    required this.previous,
    required this.rate,
    required this.keyName,
    this.invert = false,
  });

  final String label;
  final int current;
  final int previous;
  final double? rate;
  final String keyName;
  final bool invert;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    final double? r = rate;
    Color rateColor = scheme.onSurfaceVariant;
    if (r != null && r != 0) {
      final bool good = invert ? r < 0 : r > 0;
      rateColor = good
          ? AppTheme.incomeColor(Theme.of(context).brightness)
          : scheme.error;
    }

    // 【方向图标（D6）】百分比只有颜色区分好坏：红绿在色弱眼里是同一个灰。
    // 补一个箭头表达「涨还是跌」，颜色继续表达「这算好还是坏」——
    // 两件事分开，支出上涨的红箭头才不会读成「支出变好了」。
    // 0 用一条横线而不是上箭头：持平和微涨是两回事。
    final IconData? trendIcon = r == null
        ? null
        : r == 0
            ? Icons.remove_rounded
            : (r > 0
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded);

    // 【四层从上到下：谁 / 多少 / 涨跌 / 和谁比】
    // 窄格子里不能像原来那样横向并排，只能往竖里排。顺序按读的人关心
    // 的先后：先确认这是哪项，再看本月多少，再看变化，最后才追上月基数。
    // 金额用 titleMedium（不是 titleSmall）—— 三格并排后每格更窄，字反而
    // 要比原来大一点才压得住卡片。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typography.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontSize: AppTheme.fontSizeLabel,
          ),
        ),
        const SizedBox(height: 4),
        MoneyText(
          current,
          textKey: ValueKey<String>(keyName),
          style: typography.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 3),
        // 【为什么这里可能整块不显示】
        // 上月没有任何流水时，这里已经写了「上月无数据」，
        // 再挂一个「上月 ￥0.00」是同一件事说两遍。
        // 只在「上月真有数」或者「上月是 0 但对比率有意义」时才显示。
        if (trendIcon != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(trendIcon, size: 11, color: rateColor),
              const SizedBox(width: 1),
              Flexible(
                child: Text(
                  Analytics.rateText(rate),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typography.bodySmall?.copyWith(
                    color: rateColor,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            ],
          )
        else
          Text(
            Analytics.rateText(rate),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        if (previous != 0 || rate != null) ...<Widget>[
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(
                child: MoneyText(
                  previous,
                  fitted: false,
                  style: typography.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _CompareGap extends StatelessWidget {
  const _CompareGap({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    // 0.5 宽的竖线而不是 Divider：竖线只做分隔，不能像边框那样抢视线，
    // 也不能把三格推成三张独立的卡。
    return Container(
      width: 0.5,
      margin: const EdgeInsets.symmetric(horizontal: 10),
      color: scheme.outlineVariant.withValues(alpha: 0.4),
    );
  }
}

/// 分类排行的一行（D2）。
///
/// 占比条统一走 [LedgerProgressBar]（C4 的规范：圆角 = 高度的一半、
/// 轨道用 surfaceContainerHighest），条形颜色取分类身份色（C2），
/// 轨道取同一个色的淡底 —— 条长得越满，底色越像那个分类。
///
/// 点一行会进入「聚焦」态：行底铺分类淡色、条加粗到 10px、名称与金额加重。
/// 纯本地视觉状态，不碰任何 provider —— 排行是只读的，
/// 给它接一个「选中某分类」的全局状态会引出没人用的空分支。
class _RankRow extends StatefulWidget {
  const _RankRow({
    super.key,
    required this.index,
    required this.slice,
    required this.dimension,
    this.onOpen,
  });

  final int index;
  final RankSlice slice;
  final RankingDimension dimension;

  /// 点这一行去哪里。null = 没有对应明细可看，退回本页聚焦。
  ///
  /// 【为什么是回调而不是让行自己去 ref.read】这一行是 StatefulWidget，
  /// 它的 State 只该管「有没有被点亮」这种视觉状态；跳转要拼的筛选条件
  /// 来自页面级的 month / dimension，让行自己去读等于把页面语义下放。
  final VoidCallback? onOpen;

  @override
  State<_RankRow> createState() => _RankRowState();
}

class _RankRowState extends State<_RankRow> {
  bool _focused = false;

  void _toggle() => setState(() => _focused = !_focused);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final String name = widget.slice.label;
    final String? iconKey = widget.slice.iconKey;
    final Color tint = CategoryTint.foreground(context, iconKey);
    final Color tintWash = CategoryTint.background(context, iconKey);

    return Padding(
      key: ValueKey<String>('analytics-rank-' + widget.slice.id),
      padding: const EdgeInsets.only(bottom: 10),
      child: PressableScale(
        child: InkWell(
          key: ValueKey<String>('analytics-rank-tap-' + widget.slice.id),
          // 【点 = 看明细，长按 = 就地聚焦】

          // 这一行写着「餐饮 ￥1280 · 23%」，用户的下一个动作必然是
          // 「哪几笔」。之前点击只把这一行加粗，等于把最想走的那条路堵上。
          // 聚焦这个动作留着，但退到长按 —— 它是个「多看一眼」的附加动作，
          // 不该占着主点击。
          onTap: widget.onOpen ?? _toggle,
          onLongPress: widget.onOpen == null ? null : _toggle,
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          child: AnimatedContainer(
            duration: AppTheme.motionFast,
            curve: AppTheme.motionCurve,
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
            decoration: BoxDecoration(
              color: _focused ? tintWash : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusField),
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 20,
                  child: Text(
                    (widget.index + 1).toString(),
                    style: typography.labelSmall?.copyWith(
                      color: _focused ? tint : scheme.onSurfaceVariant,
                      fontWeight: _focused ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.bodyMedium?.copyWith(
                                fontWeight: _focused ? FontWeight.w600 : null,
                              ),
                            ),
                          ),
                          MoneyText(
                            widget.slice.amountCents,
                            style: typography.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 44,
                            child: Text(
                              (widget.slice.share * 100).toStringAsFixed(0) +
                                  '%',
                              textAlign: TextAlign.right,
                              style: typography.bodySmall?.copyWith(
                                color:
                                    _focused ? tint : scheme.onSurfaceVariant,
                                fontWeight: _focused ? FontWeight.w600 : null,
                              ),
                            ),
                          ),
                          // 【可点提示（V12 批 1）】这一行原来只有名称、金额、
                          // 百分比，长得和旁边的只读文字一模一样。既然现在点
                          // 一下会跳到筛好的流水，就得给一个「这里能进去」的记号；
                          // 14px 的小箭头不抢眼，但足以让手指知道该不该按。
                          if (widget.onOpen != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 2),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: scheme.onSurfaceVariant
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      // 占比条走分类自己的色（C2），与首页流水行的图标、
                      // 记账页的分类格是同一个色 —— 扫一眼就能把排行和流水对上。
                      // 高度用 TweenAnimationBuilder 过渡，聚焦时从 6 长到 10。
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          end: _focused
                              ? LedgerProgressBar.thick
                              : LedgerProgressBar.thin,
                        ),
                        duration: AppTheme.motionBase,
                        curve: AppTheme.motionCurve,
                        builder: (BuildContext context, double height, _) {
                          return LedgerProgressBar(
                            barKey: ValueKey<String>(
                              'analytics-rank-bar-' + widget.slice.id,
                            ),
                            value: widget.slice.share,
                            color: tint,
                            trackColor: tintWash,
                            height: height,
                          );
                        },
                      ),
                    ],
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

/// 排行维度切换条（V9 一）。
///
/// 【为什么用胶囊横排而不是下拉】四个选项、每个两个字，横排一屏放得下，
/// 点一下就换，没有「展开—选择—收起」三步。下拉适合十个以上的选项，
/// 这里用它只是把简单的事做复杂。
///
/// 【为什么选中态给实心主色底】这一排是「现在在看哪个口径」的开关，
/// 不是导航。它必须一眼看出当前是哪个，所以选中项走主色实底、
/// 未选中项只有淡槽色，和分段控件的语义一致。
class _DimensionBar extends StatelessWidget {
  const _DimensionBar({required this.current, required this.onSelect});

  final RankingDimension current;
  final ValueChanged<RankingDimension> onSelect;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return SizedBox(
      key: const ValueKey<String>('ranking-dimension-bar'),
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: RankingDimension.values.length,
        separatorBuilder: (BuildContext _, int __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final RankingDimension d = RankingDimension.values[i];
          final bool selected = d == current;
          return PressableScale(
            child: InkWell(
              key: ValueKey<String>('ranking-dimension-' + d.value),
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              onTap: () => onSelect(d),
              child: AnimatedContainer(
                duration: AppTheme.motionFast,
                curve: AppTheme.motionCurve,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.primary
                      : AppTheme.insetFill(scheme, darkAlpha: 0.4),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
                child: Text(
                  d.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color:
                        selected ? scheme.onPrimary : scheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 把排行的一行翻译成「跳过去要看哪几笔」（V12 批 1）。
///
/// 返回 null 表示这一行点了没地方去，调用方保持原来的本页聚焦行为。
/// 三种情况返回 null：
/// 1. `slice.key == null` —— 「未分类 / 未归属 / 无账户 / 无标签」这些
///    切片没有 id，拼不出条件；
/// 2. 维度是标签但标签名恰好是空串；
/// 3. 理论上不会到的分支，留着返回 null 比抛异常稳。
///
/// 【为什么日期区间和 type 必须一起带上】排行算的是「某个月的支出」，
/// 只带分类 id 跳过去会变成「全时段餐饮」——用户刚看到 ￥1280，
/// 跳过去看见 ￥9800，第一反应是数字错了，而不是「哦这是全时段」。
/// 顺带把 type 定成 expense：账户维度下，一个账户既有支出也有收入，
/// 不定类型跳过去条数会比排行里的 count 多。
VoidCallback? _openTargetOf(
  BuildContext context,
  WidgetRef ref,
  RankSlice slice,
  RankingDimension dimension,
  DateTime month,
  AnalyticsSpan span,
) {
  final String? key = slice.key;
  if (key == null || key.isEmpty) return null;
  // 【V19】年口径下窗口是整年：从 1 月 1 日零点到下一年 1 月 1 日零点
  // 再减 1 毫秒。和按月同一套「左闭右开换个写法」，不留半毫秒缝隙。
  final bool byYear = span == AnalyticsSpan.year;
  final DateTime windowStart =
      byYear ? DateTime(month.year) : DateTime(month.year, month.month);
  final TransactionFilter base = TransactionFilter(
    startDate: windowStart.millisecondsSinceEpoch,
    // 用「下月 1 日零点」再减 1 毫秒当右边界：filter 的 endDate 是闭区间，
    // 而流水 date 是毫秒戳，直接传下月 1 日会把下月第一笔也算进来。
    endDate: (byYear
                ? DateTime(month.year + 1)
                : DateTime(month.year, month.month + 1))
            .millisecondsSinceEpoch -
        1,
    type: TransactionType.expense,
  );
  final TransactionFilter filter = switch (dimension) {
    RankingDimension.category => base.copyWith(categoryIds: <String>{key}),
    RankingDimension.account => base.copyWith(accountIds: <String>{key}),
    RankingDimension.project => base.copyWith(projectIds: <String>{key}),
    RankingDimension.tag => base.copyWith(tagIds: <String>{key}),
  };
  return () {
    ref.read(transactionFilterProvider.notifier).setFilter(filter);
    TransactionListScreen.push(context);
  };
}

/// 空态提示按维度换一句话：说清「这个维度上为什么是空的」。
String _emptyHintOf(RankingDimension dimension) {
  return switch (dimension) {
    RankingDimension.category => '记几笔，这里会按金额排出花得最多的几类。',
    RankingDimension.project => '把支出归到副业或专项上，这里就能看出各花多少。',
    RankingDimension.account => '钱从哪个账户出去，这里按账户合计。',
    RankingDimension.tag => '给流水挂上标签，这里就能看出哪类花销最费钱。',
  };
}

/// 当前看的时间点是不是「现在」（决定要不要给「回到现在」的入口）。
/// 把复盘页的时间口径翻成一条毫秒区间（V53）。
///
/// 年口径给整年（1 月 1 日 00:00 到 12 月 31 日 23:59:59.999），
/// 月口径给整月。流水段拿它去设筛选区间 —— 页头写「2026 年」，
/// 列表就只能是 2026 年的流水。
(int, int) _periodRange(DateTime month, AnalyticsSpan span) {
  if (span == AnalyticsSpan.year) {
    final DateTime from = DateTime(month.year);
    return (
      from.millisecondsSinceEpoch,
      DateTime(month.year + 1).millisecondsSinceEpoch - 1,
    );
  }
  final DateTime from = DateTime(month.year, month.month);
  return (
    from.millisecondsSinceEpoch,
    DateTime(month.year, month.month + 1).millisecondsSinceEpoch - 1,
  );
}

bool _atCurrentPeriod(DateTime month, AnalyticsSpan span) {
  final DateTime now = DateTime.now();
  if (span == AnalyticsSpan.year) return month.year == now.year;
  return month.year == now.year && month.month == now.month;
}

/// 打开月份 / 年份选择面板。
///
/// 【为什么走面板而不是在页头放两个下拉】两个下拉要常驻横向空间（约 200px），
/// 窄屏上会把「回到现在」和箭头一起挤掉。收进面板后页头只留一行，
/// 点一下弹 12 格，选完即走。
Future<void> _pickPeriod(
  BuildContext context,
  WidgetRef ref,
  AnalyticsSpan span,
  DateTime month,
) async {
  if (span == AnalyticsSpan.year) {
    final int? picked = await showYearPickerSheet(context, current: month.year);
    if (picked == null) return;
    ref.read(analyticsMonthProvider.notifier).setMonth(DateTime(picked, 1));
    return;
  }
  final DateTime? picked = await showMonthPickerSheet(context, current: month);
  if (picked == null) return;
  ref.read(analyticsMonthProvider.notifier).setMonth(picked);
}
