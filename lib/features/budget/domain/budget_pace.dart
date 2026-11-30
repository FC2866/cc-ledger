/// 预算的节奏：这个月还剩几天、一天还能花多少。
///
/// 【为什么是独立文件而不是塞进 BudgetSnapshot】天数依赖「现在几点」，
/// 而 BudgetSnapshot 是「某个月的静态事实」。把时钟塞进值对象，
/// 同一个快照在不同时刻会给出不同答案，测试里也没法固定 —— 于是
/// 这里只放两个吃参数、不读时钟的纯函数，调用方把 now 传进来。
library;

/// 这个月还剩几天（含今天）。
///
/// 已经过去的月份返回 0（不是负数），未来的月份返回整月天数。
/// 用「当月天数 - 今天几号 + 1」而不是 DateTime.difference().inDays：
/// 后者在夏令时切换那天会少一天（差值是 23 小时，inDays 截成 0）。
int remainingDaysInMonth({required DateTime month, required DateTime now}) {
  final int daysInMonth = DateTime(month.year, month.month + 1, 0).day;
  if (now.year == month.year && now.month == month.month) {
    return daysInMonth - now.day + 1;
  }
  if (now.isBefore(DateTime(month.year, month.month))) {
    return daysInMonth;
  }
  return 0;
}

/// 剩余额度摊到剩余天数上，一天还能花多少（分）。
///
/// 返回 null 的三种情形都是「这个数没有意义」，而不是 0：
/// 已经超支（剩余为负）、本月已经过完（天数 0）、本来就没设预算。
/// 取整用向下取整 —— 按这个数花，月底不会超。
int? dailyAllowanceCents({required int remainingCents, required int daysLeft}) {
  if (remainingCents <= 0 || daysLeft <= 0) return null;
  return remainingCents ~/ daysLeft;
}
