import 'package:flutter/foundation.dart';

import '../../transactions/data/models/transaction_model.dart';

/// 一天在某个时间窗口里的记账痕迹。
///
/// 只服务首页那两条横条（本月日历条 / 连续记账），所以刻意做得极小：
/// 日、笔数、支出、收入。把整笔流水搬进来会让这个值对象变成
/// TransactionModel 的副本，调用方又要重新算一遍汇总。
@immutable
class DayBucket {
  const DayBucket({
    required this.day,
    required this.count,
    required this.expenseCents,
    required this.incomeCents,
  });

  /// 当月第几天（1..31）。跨月信息在分桶时就已经丢掉了。
  final int day;

  /// 这一天的流水笔数（转账计入：它在日历上也是一次「我记了账」）。
  final int count;

  final int expenseCents;
  final int incomeCents;

  bool get isEmpty => count == 0;
}

/// 本地某一天的零点毫秒。
///
/// 全应用统一用它做「日」的主键：直接拿 [DateTime.millisecondsSinceEpoch]
/// 去分组会把同一天拆成 24 份，而按 UTC 归零在东八区会把凌晨 8 点前
/// 的账算到前一天。
int dayStartMs(int milliseconds) {
  final DateTime local = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  return DateTime(local.year, local.month, local.day).millisecondsSinceEpoch;
}

/// 把一批流水按「当月第几天」分桶。
///
/// 落在窗口外的行被丢掉：DAO 已经按区间查过，这里兜的是「区间给宽了」
/// 这种调用错误 —— 静默丢弃比让 31 号之后的行挤进 31 号格子里好。
List<DayBucket> bucketMonthByDay(
  List<TransactionModel> rows, {
  required DateTime month,
}) {
  final int startMs = DateTime(month.year, month.month).millisecondsSinceEpoch;
  final int endMs =
      DateTime(month.year, month.month + 1).millisecondsSinceEpoch;
  final int daysInMonth = DateTime(month.year, month.month + 1, 0).day;

  final List<int> counts = List<int>.filled(daysInMonth, 0);
  final List<int> expenses = List<int>.filled(daysInMonth, 0);
  final List<int> incomes = List<int>.filled(daysInMonth, 0);

  for (final TransactionModel t in rows) {
    if (t.date < startMs || t.date >= endMs) continue;
    final DateTime local = DateTime.fromMillisecondsSinceEpoch(t.date);
    final int index = local.day - 1;
    if (index < 0 || index >= daysInMonth) continue;
    counts[index] += 1;
    switch (t.type) {
      case TransactionType.income:
        incomes[index] += t.amountCents;
      case TransactionType.expense:
        expenses[index] += t.amountCents;
      case TransactionType.transfer:
        // 转账也算「这天记过账」，但不进收支。
        break;
    }
  }

  return List<DayBucket>.generate(
    daysInMonth,
    (int i) => DayBucket(
      day: i + 1,
      count: counts[i],
      expenseCents: expenses[i],
      incomeCents: incomes[i],
    ),
    growable: false,
  );
}

/// 连续记账天数。
///
/// 规则（与主流打卡类产品一致）：
/// - 从今天往回数，今天记了就含今天；今天还没记，从昨天起算 ——
///   否则每天零点一过，所有人的连续天数都会先归零一次。
/// - 只认「那一天有至少一笔流水」，不看金额。
///
/// [daysWithEntries] 是 [dayStartMs] 归零后的毫秒集合。
int streakDays(Set<int> daysWithEntries, {required DateTime today}) {
  if (daysWithEntries.isEmpty) return 0;
  final int todayMs =
      DateTime(today.year, today.month, today.day).millisecondsSinceEpoch;
  const int dayMs = 24 * 60 * 60 * 1000;

  int cursor = daysWithEntries.contains(todayMs) ? todayMs : todayMs - dayMs;
  int streak = 0;
  while (daysWithEntries.contains(cursor)) {
    streak += 1;
    cursor -= dayMs;
  }
  return streak;
}

/// 连续记账的里程碑（天）。
///
/// 取 3 / 7 / 14 / 30 / 60：前三档给新手「再撑两天就有一格亮」的即时反馈，
/// 后两档是给老用户的长期目标。再密就变成每天都亮，失去意义。
const List<int> kStreakMilestones = <int>[3, 7, 14, 30, 60];

/// 连续记账的读数。
@immutable
class DashboardStreak {
  const DashboardStreak({
    required this.days,
    required this.daysWithEntries,
    required this.todayMs,
  });

  static const DashboardStreak empty = DashboardStreak(
    days: 0,
    daysWithEntries: <int>{},
    todayMs: 0,
  );

  /// 连续天数。
  final int days;

  /// 有流水的日期集合（已按本地零点归零）。
  final Set<int> daysWithEntries;

  /// 今天的零点毫秒，供「今天记没记」这类判断复用。
  final int todayMs;

  /// 下一个尚未达成的里程碑；全部达成时为 null。
  int? get nextMilestone {
    for (final int m in kStreakMilestones) {
      if (days < m) return m;
    }
    return null;
  }

  /// 到下一个里程碑还差几天；全部达成时为 0。
  int get toNextMilestone {
    final int? next = nextMilestone;
    return next == null ? 0 : next - days;
  }
}
