/// 分析类卡片的数据载体：预算节奏、环比对比、分类占比。
///
/// 【为什么这些不是「答案」而是「数据」】一期只做查账与记账，但二期要上
/// 预算水位卡与对比微图卡。先把数据结构定死，是为了让「算数」这件事只
/// 发生在一个地方 —— 页面（和以后的模型增强层）只负责摆，不负责算。
/// 一旦允许卡片自己拿原始流水现算，就会出现「卡片说 3200，复盘页说 3150」
/// 这种同一本账两个数的事故。
///
/// 三条硬口径，写在这里当契约：
/// 1. 所有金额是 int 分，永不出 double。
/// 2. 除零与无基线都不出百分比 —— 分母为 0 时 deltaPercent 返回 null，
///    由 UI 改成「上期无记录」或直接比绝对金额。
/// 3. 占比的分母严格是同收支类型的总额，不同类混算等于撒谎。
library;

/// 预算节奏卡。
class BudgetPaceData {
  const BudgetPaceData({
    required this.monthLabel,
    required this.budgetCents,
    required this.spentCents,
    required this.remainingDays,
    required this.currentPaceCents,
    this.dailyAllowanceCents,
  });

  /// '2026年11月'。
  final String monthLabel;

  /// 本月总额度（分）。> 0 才有这张卡，0 表示没设预算。
  final int budgetCents;

  /// 本月已花（分）。
  final int spentCents;

  /// 本月还剩几天（含今天），至少 1，避免除零。
  final int remainingDays;

  /// 按目前节奏平均每天花了多少（分）。
  ///
  /// 用「已过天数」而不是「全月天数」：月中问「我的节奏」，
  /// 分母是全月的话每个月的 5 号都显得极其节俭，那是个假的安心感。
  final int currentPaceCents;

  /// 剩余额度摊到剩余天数，一天还能花多少（分）。
  ///
  /// null = 已经超支或本月已过完 —— 这种时候给一个数字反而是误导，
  /// 卡片改成直说「已经超了 ¥xx」。
  final int? dailyAllowanceCents;

  /// 剩余额度（分）。可能为负（超支）。
  int get remainingCents => budgetCents - spentCents;

  bool get isOverBudget => remainingCents < 0;

  /// 已用百分比（0 起，可能 > 100）。budgetCents 恒 > 0，不会除零。
  int get usedPercent => (spentCents * 100) ~/ budgetCents;

  /// 剩余日均比当前节奏紧还是松。
  ///
  /// null = 算不出（超支 / 已过完），UI 就不要画这条对比。
  bool? get isPaceTighter {
    final int? allowance = dailyAllowanceCents;
    if (allowance == null) return null;
    return currentPaceCents > allowance;
  }
}

/// 环比 / 同比对比卡。
class CompareCardData {
  const CompareCardData({
    required this.title,
    required this.currentLabel,
    required this.previousLabel,
    required this.currentCents,
    required this.previousCents,
    this.isExpense = true,
  });

  /// '本月 vs 上月' / '今年 vs 去年'。
  final String title;

  final String currentLabel;
  final String previousLabel;

  final int currentCents;
  final int previousCents;
  final bool isExpense;

  /// 变化百分比（绝对值）。
  ///
  /// **上期为 0 时返回 null**，这是本文件最重要的一行：
  /// 上个月没记账，这个月花了 3000，三千除以零在数学上是无穷，
  /// 在 UI 上是「增长 999%」这种没人信的鬼话。null 让 UI 直接比绝对金额。
  int? get deltaPercent {
    if (previousCents == 0) return null;
    final int diff = currentCents - previousCents;
    // 先乘后除，全程整数；方向交给 isUp 表达，这里只给幅度。
    return (diff.abs() * 100) ~/ previousCents;
  }

  /// 涨了还是跌了。相等时返回 false（不涨不跌不该画箭头）。
  bool get isUp => currentCents > previousCents;

  bool get isFlat => currentCents == previousCents;

  /// 差额（分），带符号。
  int get deltaCents => currentCents - previousCents;

  /// 有没有可比的上期。UI 据此决定画百分比还是画「上期无记录」。
  bool get hasBaseline => previousCents > 0;
}

/// 分类占比卡里的一根条。
class ShareBarData {
  const ShareBarData({
    required this.name,
    required this.cents,
    required this.count,
    this.icon,
  });

  final String name;
  final int cents;
  final int count;
  final String? icon;
}

/// 分类占比卡。
class ShareCardData {
  const ShareCardData({
    required this.totalCents,
    required this.bars,
    this.rangeLabel,
    this.isExpense = true,
  });

  /// 同收支类型的总额（分）。这是所有占比的分母。
  final int totalCents;

  /// 已排好序的前几类，最后一根可能是「其他」。
  final List<ShareBarData> bars;

  final String? rangeLabel;
  final bool isExpense;

  bool get isEmpty => bars.isEmpty || totalCents <= 0;

  /// 某一类占总数的百分比（0-100，向下取整）。
  ///
  /// totalCents 为 0 时返回 0 而不是崩 —— 空数据下这条会被 isEmpty 拦掉，
  /// 但别的地方（导出、日志）也可能顺手调它。
  int percentOf(ShareBarData bar) {
    if (totalCents <= 0) return 0;
    return (bar.cents * 100) ~/ totalCents;
  }
}
