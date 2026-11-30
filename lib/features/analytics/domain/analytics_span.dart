import 'package:flutter/foundation.dart';

/// 复盘页的时间口径（V19）。
///
/// 【为什么单独抽一个枚举，而不复用 [BreakdownScale]】后者是「扇形图看多长
/// 一段时间」，有四档；复盘页要的是一个更粗的东西 —— 整页看月还是看年。
/// 两者在复盘页上会退化成同一个开关（选月就是月扇区，选年就是年扇区），
/// 但它们是两个概念：首页的扇形图也用 [BreakdownScale]，却没有「年」这回事。
enum AnalyticsSpan {
  month('month', '月'),
  year('year', '年');

  const AnalyticsSpan(this.value, this.label);

  final String value;
  final String label;

  static AnalyticsSpan fromValue(String? raw) {
    for (final AnalyticsSpan s in AnalyticsSpan.values) {
      if (s.value == raw) return s;
    }
    return AnalyticsSpan.month;
  }
}

/// 月份上限：不能晚于当前月。
///
/// 【为什么需要】改之前 [AnalyticsMonth.shift] 没有上界，点四下「下一月」
/// 就能翻到明年 —— 那时整页都是 0，用户会以为数据丢了。复盘看的是过去，
/// 未来没有可复盘的。
DateTime clampToMonth(DateTime month, {DateTime? now}) {
  final DateTime today = now ?? DateTime.now();
  final DateTime floor = DateTime(1970);
  final DateTime ceiling = DateTime(today.year, today.month);
  final DateTime normalized = DateTime(month.year, month.month);
  if (normalized.isAfter(ceiling)) return ceiling;
  if (normalized.isBefore(floor)) return floor;
  return normalized;
}

/// 年份上限：不能晚于今年。
int clampToYear(int year, {DateTime? now}) {
  final int thisYear = (now ?? DateTime.now()).year;
  if (year > thisYear) return thisYear;
  if (year < 1970) return 1970;
  return year;
}

/// 调试与 key 用：把口径与时间点拼成一个稳定标识。
@visibleForTesting
String spanDebugLabel(AnalyticsSpan span, {DateTime? month, int? year}) {
  if (span == AnalyticsSpan.year) return 'year:' + (year ?? 0).toString();
  final DateTime m = month ?? DateTime(1970);
  return 'month:' + m.year.toString() + '-' + m.month.toString();
}
