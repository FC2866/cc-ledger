import 'analytics_chart_style.dart';
import 'analytics_ranking.dart';
import 'analytics_span.dart';
import '../../transactions/data/models/transaction_model.dart';

/// 复盘页的「口径记忆」（V22 / L16）。
///
/// 【为什么需要它】改之前每次进复盘页，口径永远是月、永远从本月开始、
/// 画法永远是柱子、排行永远按分类。可复盘这件事本身就是连续的：用户上周
/// 翻到 2024 年看全年结构，今天再进来，他要接着看，而不是被扔回本月。
///
/// 【为什么是一个不可变的包，而不是五个各自读盘的 AsyncNotifier】
/// 这五个口径被十几处同步 `ref.watch(...)` 当成普通值用（排行、构成、
/// 趋势图、资产卡都要读），改成 AsyncValue 会让每处都多一层 `.valueOrNull`，
/// 且首帧会先按默认值渲染再跳一次。现在盘只读一次（`main()` 里），
/// 读到的结果通过 `ProviderScope.overrides` 注入成同步值 —— 第一帧就是
/// 用户上次的选择，没有闪烁。
///
/// 【为什么没有 segment】分段是页内的「翻到第几屏」，不是口径。记住它
/// 的结果是下次进复盘直接落在「排行」这一屏，而用户多半是想先看总览。
/// 视图状态里只有真正影响「看到什么数」的那几个值得记。
class AnalyticsPrefs {
  const AnalyticsPrefs({
    this.span = AnalyticsSpan.month,
    this.chartStyle = AnalyticsChartStyle.bar,
    this.rankingDimension = RankingDimension.category,
    this.breakdownType = TransactionType.expense,
    this.month,
  });

  /// 整页看月还是看年。
  final AnalyticsSpan span;

  /// 趋势图的画法。
  final AnalyticsChartStyle chartStyle;

  /// 排行按什么维度切分。
  final RankingDimension rankingDimension;

  /// 构成卡看支出还是看收入。
  final TransactionType breakdownType;

  /// 上次看的月份（每月 1 日零点）。null = 没存过，进页面回本月。
  ///
  /// 【为什么存「月」而不是存一个时间戳】复盘页的锚点本来就是月；
  /// 反序列化时还要再夹一次上界（存储里可能留着未来的月份，比如
  /// 系统时钟被往后调过），存成 'YYYY-MM' 最省事也最不容易解析歪。
  final DateTime? month;

  AnalyticsPrefs copyWith({
    AnalyticsSpan? span,
    AnalyticsChartStyle? chartStyle,
    RankingDimension? rankingDimension,
    TransactionType? breakdownType,
    DateTime? month,
  }) {
    return AnalyticsPrefs(
      span: span ?? this.span,
      chartStyle: chartStyle ?? this.chartStyle,
      rankingDimension: rankingDimension ?? this.rankingDimension,
      breakdownType: breakdownType ?? this.breakdownType,
      month: month ?? this.month,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AnalyticsPrefs &&
      other.span == span &&
      other.chartStyle == chartStyle &&
      other.rankingDimension == rankingDimension &&
      other.breakdownType == breakdownType &&
      other.month == month;

  @override
  int get hashCode => Object.hash(
        span,
        chartStyle,
        rankingDimension,
        breakdownType,
        month,
      );
}
