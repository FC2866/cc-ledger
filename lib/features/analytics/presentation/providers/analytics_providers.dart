import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/providers/category_providers.dart';
import '../../../transactions/data/transaction_dao.dart';
import '../../domain/analytics.dart';
import '../../domain/analytics_ranking.dart';
import '../../domain/analytics_chart_style.dart';
import '../../domain/analytics_span.dart';
import 'analytics_prefs_store.dart';

/// 复盘页观察的月数（指令 22 四①）。
const int kTrendMonths = 6;

/// 复盘页的页内分段（V14 / P0-3）。
///
/// 【为什么分段】改之前五段内容一路滚到底：趋势、对比、热力图、排行、
/// 逐月对比全在一页，600px 的屏上想看排行要滑三次，滑到底又忘了上面
/// 的对比说了什么。分段把「看走向 / 看结构 / 看排名」三件事拆开，
/// 每段自己滚，切换成本是一次点击。
///
/// 【为什么不拆成三个页面】它们共用同一个月份。拆页就要在三个页面之间
/// 传月份、各自放一个步进器，翻月得翻三次。
enum AnalyticsSegment {
  overview('overview', '总览'),
  detail('detail', '明细'),
  ranking('ranking', '排行'),

  /// 【V31 / 流水并进复盘】底部原来第二个 tab 是「流水」，现在那一格给了
  /// 账本助手，流水明细变成复盘页的第四段。
  ///
  /// 【为什么是段而不是子页】流水页自带筛选、批量、月份条 —— 它需要的
  /// 是一整块可滚区域，塞进复盘页的 ListView 里会变成「列表套列表」，
  /// 内层滚动和外层抢手势。所以这一段不复用复盘的分段内容区，而是直接
  /// 铺满下半屏（见 analytics_screen 的 ledger 分支），月份口径也交回
  /// 流水页自己的月份条 —— 复盘看哪个月不影响流水翻哪个月，两者本来就
  /// 是两条独立的时间轴，强行同步只会互相绊。
  ledger('ledger', '流水');

  const AnalyticsSegment(this.value, this.label);

  final String value;
  final String label;
}

class AnalyticsSegmentNotifier extends Notifier<AnalyticsSegment> {
  @override
  AnalyticsSegment build() => AnalyticsSegment.overview;

  void select(AnalyticsSegment segment) {
    if (state == segment) return;
    state = segment;
  }
}

final analyticsSegmentProvider =
    NotifierProvider<AnalyticsSegmentNotifier, AnalyticsSegment>(
  AnalyticsSegmentNotifier.new,
);

/// 复盘页的时间口径（V19）：整页看月，还是整页看年。
class AnalyticsSpanNotifier extends Notifier<AnalyticsSpan> {
  @override
  AnalyticsSpan build() {
    // 【V22 / L16】初值来自启动时读的盘。
    //
    // 这里用 read 而不是 watch：watch 会让这个 Notifier 在口径包被替换时
    // 重建，把用户刚选的档位又冲回盘里那个 —— 而盘里那个正是这次选择的
    // 上一版。read 只取一次初值，之后 state 就是唯一事实。
    return ref.read(analyticsPrefsProvider).span;
  }

  void select(AnalyticsSpan span) {
    if (state == span) return;
    state = span;
    // 先改内存再落盘，且不等写完：切档的手感不该被一次磁盘写卡住。
    unawaited(ref.read(analyticsPrefsStoreProvider).saveSpan(span));
    // 从年切回月时，锚点那个月的「月」可能已经被年口径用过（比如先翻到
    // 2024 年、锚点仍是 12 月，回到月口径就是未来月份）。切档时收一次。
    ref.read(analyticsMonthProvider.notifier).clampToNow();
  }
}

final analyticsSpanProvider =
    NotifierProvider<AnalyticsSpanNotifier, AnalyticsSpan>(
  AnalyticsSpanNotifier.new,
);

/// 趋势图的画法（V20）：柱还是线。
///
/// 【为什么不放进 TrendChart 自己的 State】那张图会因为「切到年口径」
/// 被整段重建（外层 when 换了一次子树），内部状态跟着丢 —— 用户切了折线、
/// 翻一下年就退回柱子，会以为开关不生效。放到 provider 里，翻月、切口径、
/// 切分段都不影响它。
class AnalyticsChartStyleNotifier extends Notifier<AnalyticsChartStyle> {
  @override
  AnalyticsChartStyle build() => ref.read(analyticsPrefsProvider).chartStyle;

  void select(AnalyticsChartStyle style) {
    if (state == style) return;
    state = style;
    unawaited(ref.read(analyticsPrefsStoreProvider).saveChartStyle(style));
  }
}

final analyticsChartStyleProvider =
    NotifierProvider<AnalyticsChartStyleNotifier, AnalyticsChartStyle>(
  AnalyticsChartStyleNotifier.new,
);

/// 复盘页当前观察的月份（每月 1 日零点）。
///
/// 年口径下只有 `year` 有用，`month` 仍是月口径的锚点 —— 一份状态
/// 撑两个口径，翻年与翻月不会互相打架。
class AnalyticsMonth extends Notifier<DateTime> {
  @override
  DateTime build() {
    // 【V22 / L16】上次看到哪个月，下次进来还接着看。
    //
    // 存的值可能已经过期（比如存的是 2027 年 3 月，但用户把系统时钟
    // 调回来了），所以无论如何都过一遍 clampToMonth：它只夹上界到当月，
    // 下界到 1970。没有这个夹取，用户会落在一个永远没有数据的月份，
    // 而且点「回到现在」都救不回来（那个按钮只在非当前周期才亮）。
    final DateTime? saved = ref.read(analyticsPrefsProvider).month;
    if (saved != null) return clampToMonth(saved);
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  void setMonth(DateTime month) {
    state = clampToMonth(month);
    _persist();
  }

  /// 前后翻一格：月口径翻月，年口径翻年。
  ///
  /// 【为什么不再无上界】改之前点四下「下一月」就能翻到明年，那时整页
  /// 都是 0，看起来像数据丢了。复盘看的是过去，未来没有可复盘的。
  void shift(int delta) {
    if (ref.read(analyticsSpanProvider) == AnalyticsSpan.year) {
      state = DateTime(clampToYear(state.year + delta), state.month);
      _persist();
      return;
    }
    state = clampToMonth(DateTime(state.year, state.month + delta));
    _persist();
  }

  /// 把锚点收回「不晚于当前月」。
  ///
  /// 不落盘：这是切档或读盘后的校正动作，不是用户的选择。写进去反而
  /// 会把「用户上次翻到 2024 年」这件事偷偷改成「2024 年 12 月的当月版」。
  void clampToNow() => state = clampToMonth(state);

  /// 回到本月。图表取消选中时用它把联动区块一起收回来 ——
  /// 没有这一步，取消高亮只改了画布，下半页仍停在被选中的那个月。
  void resetToToday() {
    final DateTime now = DateTime.now();
    state = DateTime(now.year, now.month);
    _persist();
  }

  /// 落盘当前锚点。fire-and-forget：翻月的手感不该等磁盘。
  void _persist() =>
      unawaited(ref.read(analyticsPrefsStoreProvider).saveMonth(state));
}

final analyticsMonthProvider =
    NotifierProvider<AnalyticsMonth, DateTime>(AnalyticsMonth.new);

/// 复盘页要用的原始流水：全盘，不限视角。
///
/// 复盘是「我这段日子过得怎么样」，不是「这个项目怎么样」，
/// 所以固定走全盘 —— 跟着视角走会让用户在项目模式下看到一个残缺的趋势图。
final analyticsTransactionsProvider =
    FutureProvider<List<TransactionModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(transactionDaoProvider).getTransactions(
        scope: LedgerScope.all,
      );
});

/// 收支趋势。月口径给最近 [kTrendMonths] 个月，年口径给该年逐月（V19）。
///
/// 【为什么同一个 provider 换两种窗口，而不是再开一个】图表组件吃的是
/// `List<MonthPoint>`，两种口径输出的都是这个类型；分成两个 provider 只会
/// 让页面多一层 when 嵌套，而它们本来就不会同时出现在一屏里。
final monthlyTrendProvider = FutureProvider<List<MonthPoint>>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  final DateTime month = ref.watch(analyticsMonthProvider);
  if (ref.watch(analyticsSpanProvider) == AnalyticsSpan.year) {
    return Analytics.yearlyMonths(rows, year: month.year);
  }
  return Analytics.monthlyTrend(
    rows,
    endMonth: month,
    months: kTrendMonths,
  );
});

/// 对比卡的数据：月口径「本月 vs 上月」，年口径「今年 vs 去年」。
final monthComparisonProvider = FutureProvider<MonthComparison>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  final DateTime month = ref.watch(analyticsMonthProvider);
  if (ref.watch(analyticsSpanProvider) == AnalyticsSpan.year) {
    return Analytics.compareYears(rows, year: month.year);
  }
  return Analytics.compareMonths(rows, month: month);
});

/// 当月逐日支出（月度热力图用）。
///
/// 和排行一样跟着 [analyticsMonthProvider] 走：翻到 9 月就该看 9 月的格子。
/// 返回的是该月每一天，包括没有花钱的天 —— 热力图的列位按星期排，
/// 缺一天整张格子都会错位，所以补齐在领域层做，不在这里过滤。
final dailySpendProvider = FutureProvider<List<DaySpendPoint>>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  return Analytics.dailySpend(
    rows,
    month: ref.watch(analyticsMonthProvider),
  );
});

/// 分类支出排行（只看支出）。
///
/// V9 起降级为「分类维度的一个特例」：页面上用的是
/// [rankingSlicesProvider]，这个 Provider 保留是因为分类饼图、
/// 分类卡等别处仍在用它的字段（share / count / categoryId）。
final categoryRankingProvider =
    FutureProvider<List<CategorySlice>>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  return Analytics.categoryBreakdown(
    rows,
    month: ref.watch(analyticsMonthProvider),
  );
});

/// 排行当前选中的切分维度（V9 一）。
///
/// 【为什么是页面级 Notifier 而不是 StatefulWidget 的局部状态】
/// 维度决定的是「这一块算什么」，它属于复盘页的视图语义，
/// 翻月、回本月、下拉刷新都不该把它重置回分类 —— 局部状态做不到这点，
/// 而 provider 天然活得比一次 build 长。
class RankingDimensionNotifier extends Notifier<RankingDimension> {
  @override
  RankingDimension build() => ref.read(analyticsPrefsProvider).rankingDimension;

  void select(RankingDimension dimension) {
    if (state == dimension) return;
    state = dimension;
    unawaited(
      ref.read(analyticsPrefsStoreProvider).saveRankingDimension(dimension),
    );
  }
}

final rankingDimensionProvider =
    NotifierProvider<RankingDimensionNotifier, RankingDimension>(
  RankingDimensionNotifier.new,
);

/// 复盘页用的分类字典（含归档分类：历史流水里可能有）。
///
/// V9 前它定义在 analytics_screen.dart 里；排行改成按维度切之后
/// provider 也要用它补名字，于是搬到这里 —— 屏幕文件不该再持有 provider。
final categoryMapForAnalyticsProvider =
    Provider<Map<String, CategoryModel>>((ref) {
  final List<CategoryModel> all =
      ref.watch(categoryListNotifierProvider).maybeWhen(
            data: (List<CategoryModel> list) => list,
            orElse: () => const <CategoryModel>[],
          );
  return <String, CategoryModel>{
    for (final CategoryModel c in all) c.id: c,
  };
});

/// 全部账户的字典（含停用账户：历史流水可能挂在它上面）。
final accountMapForAnalyticsProvider =
    FutureProvider<Map<String, AccountModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final List<AccountModel> all = await ref.watch(accountDaoProvider).getAll();
  return <String, AccountModel>{
    for (final AccountModel a in all) a.id: a,
  };
});

/// 全部项目的字典（含归档项目）。
///
/// 不复用 [ProjectListNotifier]：它只返回 active，
/// 而归档项目的历史流水仍要能显示名字，否则排行里会出现一行裸 id。
final projectMapForAnalyticsProvider =
    FutureProvider<Map<String, ProjectModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final List<ProjectModel> all = await ref.watch(projectDaoProvider).getAll();
  return <String, ProjectModel>{
    for (final ProjectModel p in all) p.id: p,
  };
});

/// 按当前维度切出来的排行。
///
/// 名字与图标在这里补齐（纯函数只负责分组与排序）：
/// 分组算得对不对用单元测试验，名字取得对不对由这一层兜。
final rankingSlicesProvider = FutureProvider<List<RankSlice>>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  final RankingDimension dimension = ref.watch(rankingDimensionProvider);
  final DateTime month = ref.watch(analyticsMonthProvider);
  // 【V19】年口径下整页看一年，排行也跟着看一年 —— 上面写着「2026 年」、
  // 下面却只排 12 月的支出，两块说的不是同一段时间。
  final bool byYear = ref.watch(analyticsSpanProvider) == AnalyticsSpan.year;

  switch (dimension) {
    case RankingDimension.category:
      final Map<String, CategoryModel> map =
          ref.watch(categoryMapForAnalyticsProvider);
      return RankingCalculator.rank(
        rows,
        month: byYear ? null : month,
        year: byYear ? month.year : null,
        dimension: dimension,
        labelOf: (String? key) => map[key]?.name ?? '未分类',
        iconKeyOf: (String? key) => map[key]?.icon,
      );
    case RankingDimension.project:
      final Map<String, ProjectModel> map =
          await ref.watch(projectMapForAnalyticsProvider.future);
      return RankingCalculator.rank(
        rows,
        month: byYear ? null : month,
        year: byYear ? month.year : null,
        dimension: dimension,
        labelOf: (String? key) => map[key]?.name ?? '未归属',
      );
    case RankingDimension.account:
      final Map<String, AccountModel> map =
          await ref.watch(accountMapForAnalyticsProvider.future);
      return RankingCalculator.rank(
        rows,
        month: byYear ? null : month,
        year: byYear ? month.year : null,
        dimension: dimension,
        labelOf: (String? key) => map[key]?.name ?? '无账户',
        iconKeyOf: (String? key) => map[key]?.icon,
      );
    case RankingDimension.tag:
      return RankingCalculator.rank(
        rows,
        month: byYear ? null : month,
        year: byYear ? month.year : null,
        dimension: dimension,
      );
  }
});
