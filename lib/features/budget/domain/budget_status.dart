import 'package:flutter/foundation.dart';

/// 预算的健康度。三态而不是「超没超」两态。
///
/// 【为什么要有 warning】只剩两成时还画成绿色，等用户看见红色已经花完了。
/// 预警的价值在于它出现在还能改的时候 —— 所以门槛取 80%：这是「还剩一点
/// 余地，但该看一眼」的位置，不是精确的财务指标。
enum BudgetHealth {
  /// 没设预算。不画环形，画一句「设个预算」。
  unset,

  /// 用得还宽裕（< 80%）。
  healthy,

  /// 快用完了（80% ~ 100%）。
  warning,

  /// 超了。
  over;

  /// 从「已用 / 上限」判定。上限 <= 0 一律 unset —— 0 在这里是「没设」，
  /// 不是「一分都不能花」，后者会让任何一笔消费都变成超支。
  static BudgetHealth of({required int limitCents, required int spentCents}) {
    if (limitCents <= 0) return BudgetHealth.unset;
    if (spentCents > limitCents) return BudgetHealth.over;
    // 用乘法比较而不是除法：spent / limit >= 0.8 要过一遍 double，
    // 而 spent * 100 >= limit * 80 全程整数。
    if (spentCents * 100 >= limitCents * 80) return BudgetHealth.warning;
    return BudgetHealth.healthy;
  }

  bool get isOver => this == BudgetHealth.over;
  bool get isWarning => this == BudgetHealth.warning;
  bool get isUnset => this == BudgetHealth.unset;

  /// 进度条填充比例 0.0 ~ 1.0（超支封顶 1.0，超出的部分由颜色和文案表达）。
  ///
  /// 这是全应用唯一允许出现除法的地方：进度条本质上是一个比例，
  /// **金额本身仍然是 int**，这里只是把它画出来。四舍五入到 4 位，
  /// 避免 0.7999999 这类值让环形在临界点抖。
  double progressOf({required int limitCents, required int spentCents}) {
    if (limitCents <= 0) return 0;
    final double raw = spentCents / limitCents;
    if (raw >= 1) return 1;
    if (raw <= 0) return 0;
    return (raw * 10000).round() / 10000;
  }
}

/// 一个月的预算快照：总额度 + 已用 + 各分类的额度与已用。
///
/// 全部 int 分。派生量（剩余、比例）在 getter 里现算，不落库、不缓存。
@immutable
class BudgetSnapshot {
  const BudgetSnapshot({
    required this.month,
    required this.limitCents,
    required this.spentCents,
    this.categoryLimits = const <String, int>{},
    this.categorySpent = const <String, int>{},
  });

  /// 'YYYY-MM'。
  final String month;

  /// 月度总预算，0 = 没设。
  final int limitCents;

  /// 本月已花（支出口径）。
  final int spentCents;

  /// 分类 id -> 该分类本月上限。
  final Map<String, int> categoryLimits;

  /// 分类 id -> 该分类本月已花。
  final Map<String, int> categorySpent;

  static const BudgetSnapshot empty = BudgetSnapshot(
    month: '',
    limitCents: 0,
    spentCents: 0,
  );

  BudgetHealth get health =>
      BudgetHealth.of(limitCents: limitCents, spentCents: spentCents);

  /// 剩余额度。超支时为负 —— 保留符号，因为「超了 120」和「还剩 120」
  /// 是两件事，取 abs 交给调用方，别在这里抹掉信息。
  int get remainingCents => limitCents - spentCents;

  /// 进度 0.0 ~ 1.0，超支封顶。
  double get progress =>
      BudgetHealth.of(limitCents: limitCents, spentCents: spentCents)
          .progressOf(limitCents: limitCents, spentCents: spentCents);

  /// 某个分类的健康度。没设上限的分类返回 unset。
  BudgetHealth healthOfCategory(String categoryId) {
    final int limit = categoryLimits[categoryId] ?? 0;
    final int spent = categorySpent[categoryId] ?? 0;
    return BudgetHealth.of(limitCents: limit, spentCents: spent);
  }

  bool get hasCategoryBudgets => categoryLimits.isNotEmpty;
}
