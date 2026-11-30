import 'package:flutter/foundation.dart';

import '../../transactions/data/models/transaction_model.dart';

/// 一个月的收支汇总点（复盘图表用）。
@immutable
class MonthPoint {
  const MonthPoint({
    required this.year,
    required this.month,
    required this.incomeCents,
    required this.expenseCents,
    required this.count,
  });

  final int year;
  final int month;
  final int incomeCents;
  final int expenseCents;
  final int count;

  int get netCents => incomeCents - expenseCents;

  /// 图表 X 轴标签，如「11月」；跨年时由调用方决定是否补年份。
  String get label => month.toString() + '月';

  bool get isEmpty => count == 0;
}

/// 分类支出（或收入）排行的一项。
@immutable
class CategorySlice {
  const CategorySlice({
    required this.categoryId,
    required this.amountCents,
    required this.count,
    required this.share,
  });

  /// 分类 id，null 表示「未分类」（用户删了分类但流水还在）。
  final String? categoryId;
  final int amountCents;
  final int count;

  /// 占比 0.0 ~ 1.0。
  final double share;
}

/// 某一天的花销（月度热力图用）。
///
/// 只统计支出：热力图回答的是「这个月钱花在哪几天更密」，
/// 收入混进来会把某一天的进账画成「花得多」，读起来正好相反。
@immutable
class DaySpendPoint {
  const DaySpendPoint({
    required this.day,
    required this.expenseCents,
    required this.count,
  });

  /// 当月第几天，1 起。
  final int day;
  final int expenseCents;
  final int count;

  bool get isEmpty => count == 0;
}

/// 本月 vs 上月的对比结果。
@immutable
class MonthComparison {
  const MonthComparison({
    required this.current,
    required this.previous,
  });

  final MonthPoint current;
  final MonthPoint previous;

  int get incomeDeltaCents => current.incomeCents - previous.incomeCents;

  int get expenseDeltaCents => current.expenseCents - previous.expenseCents;

  int get netDeltaCents => current.netCents - previous.netCents;

  /// 收入变化率。上月为 0 时返回 null（不是 0% —— 那是无意义的分母）。
  double? get incomeRate => previous.incomeCents == 0
      ? null
      : incomeDeltaCents / previous.incomeCents;

  double? get expenseRate => previous.expenseCents == 0
      ? null
      : expenseDeltaCents / previous.expenseCents;
}

/// 复盘统计（指令 22）。
///
/// **纯 Dart**：不碰数据库、不读时钟。输入是已经取好的流水，
/// 输出是不可变的统计结果 —— 这样「图表画得对不对」可以用单元测试穷举，
/// 不必为了看一条折线去挂一个 Widget。
class Analytics {
  const Analytics._();

  /// 最近 [months] 个月的收支趋势，**从旧到新**排列（图表 X 轴左旧右新）。
  ///
  /// 没有流水的月份也要有一个全 0 的点：否则折线会把 3 月和 5 月连成一段，
  /// 看起来像 4 月也有数据。
  static List<MonthPoint> monthlyTrend(
    List<TransactionModel> transactions, {
    required DateTime endMonth,
    int months = 6,
  }) {
    final int span = months < 1 ? 1 : months;
    final List<MonthPoint> points = <MonthPoint>[];
    for (var i = span - 1; i >= 0; i--) {
      final DateTime month = DateTime(endMonth.year, endMonth.month - i);
      final int startMs = month.millisecondsSinceEpoch;
      final int endMs =
          DateTime(month.year, month.month + 1).millisecondsSinceEpoch;
      var income = 0;
      var expense = 0;
      var count = 0;
      for (final TransactionModel t in transactions) {
        if (t.date < startMs || t.date >= endMs) continue;
        switch (t.type) {
          case TransactionType.income:
            income += t.amountCents;
            count++;
          case TransactionType.expense:
            expense += t.amountCents;
            count++;
          case TransactionType.transfer:
            break;
        }
      }
      points.add(MonthPoint(
        year: month.year,
        month: month.month,
        incomeCents: income,
        expenseCents: expense,
        count: count,
      ));
    }
    return points;
  }

  /// 某月的分类排行，金额从大到小。
  ///
  /// 转账被排除；[type] 只接受 expense / income（转账没有分类占比这回事）。
  static List<CategorySlice> categoryBreakdown(
    List<TransactionModel> transactions, {
    required DateTime month,
    TransactionType type = TransactionType.expense,
  }) {
    if (type == TransactionType.transfer) return const <CategorySlice>[];
    final int startMs = month.millisecondsSinceEpoch;
    final int endMs =
        DateTime(month.year, month.month + 1).millisecondsSinceEpoch;

    final Map<String?, int> sums = <String?, int>{};
    final Map<String?, int> counts = <String?, int>{};
    var total = 0;
    for (final TransactionModel t in transactions) {
      if (t.type != type) continue;
      if (t.date < startMs || t.date >= endMs) continue;
      sums[t.categoryId] = (sums[t.categoryId] ?? 0) + t.amountCents;
      counts[t.categoryId] = (counts[t.categoryId] ?? 0) + 1;
      total += t.amountCents;
    }
    if (total == 0) return const <CategorySlice>[];

    final List<CategorySlice> slices = sums.entries
        .map((MapEntry<String?, int> e) => CategorySlice(
              categoryId: e.key,
              amountCents: e.value,
              count: counts[e.key] ?? 0,
              share: e.value / total,
            ))
        .toList();
    slices.sort((CategorySlice a, CategorySlice b) {
      final int byAmount = b.amountCents.compareTo(a.amountCents);
      if (byAmount != 0) return byAmount;
      // 金额相同的按 id 稳定排序，避免每次刷新顺序都变。
      return (a.categoryId ?? '').compareTo(b.categoryId ?? '');
    });
    return slices;
  }

  /// 某一年的逐月收支，从 1 月排到该年最后一个月。
  ///
  /// 今年只排到当月：12 月还没到，摆一排空柱会被读成「数据丢了」。
  /// 月数不固定，所以不能拿 [monthlyTrend] 硬套（它按「最近 N 个月」回推）。
  static List<MonthPoint> yearlyMonths(
    List<TransactionModel> transactions, {
    required int year,
    DateTime? now,
  }) {
    final DateTime today = now ?? DateTime.now();
    final int lastMonth = year >= today.year ? today.month : 12;
    final List<MonthPoint> points = <MonthPoint>[];
    for (int m = 1; m <= lastMonth; m++) {
      final DateTime month = DateTime(year, m);
      final int startMs = month.millisecondsSinceEpoch;
      final int endMs = DateTime(year, m + 1).millisecondsSinceEpoch;
      var income = 0;
      var expense = 0;
      var count = 0;
      for (final TransactionModel t in transactions) {
        if (t.date < startMs || t.date >= endMs) continue;
        switch (t.type) {
          case TransactionType.income:
            income += t.amountCents;
            count++;
          case TransactionType.expense:
            expense += t.amountCents;
            count++;
          case TransactionType.transfer:
            break;
        }
      }
      points.add(MonthPoint(
        year: year,
        month: m,
        incomeCents: income,
        expenseCents: expense,
        count: count,
      ));
    }
    return points;
  }

  /// 某一年 vs 上一年。
  ///
  /// 返回值仍然用 [MonthComparison]：同一张对比卡要能同时吃月口径与年口径，
  /// 换一套类型就得写两张长得一样的卡。两个汇总点的 month 填 1 —— 年汇总
  /// 没有月份，而对比卡只读收入/支出/结余，不读 [MonthPoint.label]。
  static MonthComparison compareYears(
    List<TransactionModel> transactions, {
    required int year,
  }) {
    MonthPoint sum(int y) {
      final int startMs = DateTime(y).millisecondsSinceEpoch;
      final int endMs = DateTime(y + 1).millisecondsSinceEpoch;
      var income = 0;
      var expense = 0;
      var count = 0;
      for (final TransactionModel t in transactions) {
        if (t.date < startMs || t.date >= endMs) continue;
        switch (t.type) {
          case TransactionType.income:
            income += t.amountCents;
            count++;
          case TransactionType.expense:
            expense += t.amountCents;
            count++;
          case TransactionType.transfer:
            break;
        }
      }
      return MonthPoint(
        year: y,
        month: 1,
        incomeCents: income,
        expenseCents: expense,
        count: count,
      );
    }

    return MonthComparison(current: sum(year), previous: sum(year - 1));
  }

  /// 本月 vs 上月。
  static MonthComparison compareMonths(
    List<TransactionModel> transactions, {
    required DateTime month,
  }) {
    final List<MonthPoint> points = monthlyTrend(
      transactions,
      endMonth: month,
      months: 2,
    );
    return MonthComparison(current: points[1], previous: points[0]);
  }

  /// 某月逐日支出，返回该月每一天（1..月末），没有流水的天补 0。
  ///
  /// 补满是必须的：热力图按「星期几在第几列」排版，中间缺一天整张格子就错位了。
  /// 转账不计（它不改变净资产）；收入不计（见 [DaySpendPoint] 的说明）。
  static List<DaySpendPoint> dailySpend(
    List<TransactionModel> transactions, {
    required DateTime month,
  }) {
    final int startMs =
        DateTime(month.year, month.month).millisecondsSinceEpoch;
    final int daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final int endMs =
        DateTime(month.year, month.month + 1).millisecondsSinceEpoch;

    final List<int> sums = List<int>.filled(daysInMonth + 1, 0);
    final List<int> counts = List<int>.filled(daysInMonth + 1, 0);
    for (final TransactionModel t in transactions) {
      if (t.type != TransactionType.expense) continue;
      if (t.date < startMs || t.date >= endMs) continue;
      final DateTime day = DateTime.fromMillisecondsSinceEpoch(t.date);
      if (day.day < 1 || day.day > daysInMonth) continue;
      sums[day.day] += t.amountCents;
      counts[day.day] += 1;
    }

    return <DaySpendPoint>[
      for (var d = 1; d <= daysInMonth; d++)
        DaySpendPoint(day: d, expenseCents: sums[d], count: counts[d]),
    ];
  }

  /// 变化率的展示文案：+12.3% / -8.0% / 上月无数据。
  static String rateText(double? rate) {
    if (rate == null) return '上月无数据';
    final String sign = rate >= 0 ? '+' : '';
    return sign + (rate * 100).toStringAsFixed(1) + '%';
  }
}
