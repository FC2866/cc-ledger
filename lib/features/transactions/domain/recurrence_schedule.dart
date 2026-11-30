/// 周期账单的日期推算（指令 22）。
///
/// **纯 Dart，不读时钟**：所有函数都要求调用方传入「现在」或「上一次的到期日」，
/// 这样单元测试能穷举月末、跨年、闰年这些边界，而不用冻结系统时间。
///
/// 时间一律按**本地日期的零点**对齐（毫秒时间戳）。理由：
/// 「每月 15 日扣房租」是日历语义，不是 24 小时 x N 的秒数语义；
/// 用毫秒加法跨夏令时/跨月会漂一天。
enum RecurrenceFrequency {
  weekly('weekly', '每周'),
  monthly('monthly', '每月');

  const RecurrenceFrequency(this.value, this.label);

  final String value;
  final String label;

  static RecurrenceFrequency fromValue(String? value) {
    return RecurrenceFrequency.values.firstWhere(
      (RecurrenceFrequency f) => f.value == value,
      orElse: () => RecurrenceFrequency.monthly,
    );
  }
}

/// 一周七天的中文短名，索引 1..7 对应 DateTime.monday..sunday。
const List<String> kWeekdayShortNames = <String>[
  '',
  '周一',
  '周二',
  '周三',
  '周四',
  '周五',
  '周六',
  '周日',
];

class RecurrenceSchedule {
  const RecurrenceSchedule._();

  /// 把毫秒时间戳截到当天零点。
  static int startOfDayMs(int ms) {
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateTime(t.year, t.month, t.day).millisecondsSinceEpoch;
  }

  /// 某年某月的天数（month 为 1..12）。
  static int daysInMonth(int year, int month) =>
      DateTime(year, month + 1, 0).day;

  /// 把「每月 N 日」钳到该月实际长度：2 月 31 日 → 2 月 28/29 日。
  static DateTime clampToMonth(DateTime month, int dayOfMonth) {
    final int last = daysInMonth(month.year, month.month);
    final int day =
        dayOfMonth < 1 ? 1 : (dayOfMonth > last ? last : dayOfMonth);
    return DateTime(month.year, month.month, day);
  }

  /// 第一次到期日：不早于 [fromMs] 当天，且符合频率设置。
  ///
  /// 当天正好是周三、设置也是周三，返回**今天**（而不是下周三）——
  /// 用户上午建好计划，下午就该能在首页看到它到期。
  static int firstDueOnOrAfter({
    required int fromMs,
    required RecurrenceFrequency frequency,
    int? dayOfWeek,
    int? dayOfMonth,
  }) {
    final DateTime from =
        DateTime.fromMillisecondsSinceEpoch(startOfDayMs(fromMs));
    switch (frequency) {
      case RecurrenceFrequency.weekly:
        final int target = (dayOfWeek ?? from.weekday).clamp(1, 7);
        int delta = (target - from.weekday) % 7;
        if (delta < 0) delta += 7;
        return DateTime(from.year, from.month, from.day + delta)
            .millisecondsSinceEpoch;
      case RecurrenceFrequency.monthly:
        final int target = (dayOfMonth ?? from.day).clamp(1, 31);
        DateTime candidate = clampToMonth(from, target);
        if (candidate.isBefore(from)) {
          candidate =
              clampToMonth(DateTime(from.year, from.month + 1, 1), target);
        }
        return candidate.millisecondsSinceEpoch;
    }
  }

  /// 上一次到期日之后的下一次（严格向后推进）。
  static int nextAfter({
    required int dueMs,
    required RecurrenceFrequency frequency,
    int? dayOfWeek,
    int? dayOfMonth,
  }) {
    final DateTime due =
        DateTime.fromMillisecondsSinceEpoch(startOfDayMs(dueMs));
    switch (frequency) {
      case RecurrenceFrequency.weekly:
        return DateTime(due.year, due.month, due.day + 7)
            .millisecondsSinceEpoch;
      case RecurrenceFrequency.monthly:
        final DateTime nextMonth = DateTime(due.year, due.month + 1, 1);
        final int target = (dayOfMonth ?? due.day).clamp(1, 31);
        return clampToMonth(nextMonth, target).millisecondsSinceEpoch;
    }
  }

  /// 人类可读的频率描述，如「每周三」「每月 15 日」。
  static String describe({
    required RecurrenceFrequency frequency,
    int? dayOfWeek,
    int? dayOfMonth,
  }) {
    switch (frequency) {
      case RecurrenceFrequency.weekly:
        final int d = (dayOfWeek ?? 1).clamp(1, 7);
        return '每' + kWeekdayShortNames[d];
      case RecurrenceFrequency.monthly:
        final int d = (dayOfMonth ?? 1).clamp(1, 31);
        return '每月 ' + d.toString() + ' 日';
    }
  }

  /// 逾期天数（当天到期返回 0，未来到期返回负数）。
  static int overdueDays({required int dueMs, required int nowMs}) {
    final int today = startOfDayMs(nowMs);
    final int due = startOfDayMs(dueMs);
    return (today - due) ~/ Duration.millisecondsPerDay;
  }

  /// 是否已经到期（当天到期算到期）。
  static bool isDue({required int dueMs, required int nowMs}) =>
      startOfDayMs(dueMs) <= startOfDayMs(nowMs);

  /// 下一次到期日的展示文案：「今天」「明天」「3 天后」「逾期 2 天」。
  static String dueLabel({required int dueMs, required int nowMs}) {
    final int diff = overdueDays(dueMs: dueMs, nowMs: nowMs);
    if (diff > 0) return '逾期 ' + diff.toString() + ' 天';
    if (diff == 0) return '今天到期';
    if (diff == -1) return '明天到期';
    return (-diff).toString() + ' 天后';
  }
}
