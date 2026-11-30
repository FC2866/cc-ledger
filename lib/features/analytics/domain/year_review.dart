import 'package:flutter/foundation.dart';

import '../../transactions/data/models/transaction_model.dart';
import 'analytics.dart';

/// 年度回顾（V14 / P3-1）。
///
/// 【为什么单独一个域对象而不是复用 Analytics】复盘页回答的是「这个月怎么样」，
/// 年度回顾回答的是「这一年我是怎么过的」—— 它要的是十二月排成一排、
/// 最贵的那一类、连续记账多少天这类跨月的东西。塞进 [Analytics] 会让那个
/// 本来就 240 行的类变成一个大杂烩，而它现在的每个方法都能用一张表穷举验证。
///
/// 依然是**纯 Dart**：不碰数据库、不读时钟。年份由调用方给，
/// 这样「2025 年的回顾」在任何一天跑出来都一样。
@immutable
class YearReview {
  const YearReview({
    required this.year,
    required this.months,
    required this.totalIncomeCents,
    required this.totalExpenseCents,
    required this.daysRecorded,
    required this.longestStreakDays,
    required this.topCategoryName,
    required this.topCategoryCents,
  });

  final int year;

  /// 十二个月，从 1 月到 12 月，没有流水的月份也有一项（全 0）。
  final List<MonthPoint> months;

  final int totalIncomeCents;
  final int totalExpenseCents;

  /// 有流水的天数（不是笔数）：一个人一年记了 300 天，比记了 900 笔更有说服力。
  final int daysRecorded;

  /// 最长连续记账天数。
  final int longestStreakDays;

  /// 全年花得最多的分类名与金额。没有支出时两者分别是 null 与 0。
  final String? topCategoryName;
  final int topCategoryCents;

  int get netCents => totalIncomeCents - totalExpenseCents;

  /// 有流水的月份数。
  int get activeMonths => months.where((MonthPoint m) => !m.isEmpty).length;

  /// 花钱最多的那个月。全年没有支出时返回 null。
  MonthPoint? get peakExpenseMonth {
    MonthPoint? best;
    for (final MonthPoint m in months) {
      if (m.expenseCents <= 0) continue;
      if (best == null || m.expenseCents > best.expenseCents) best = m;
    }
    return best;
  }

  /// 收入最高的那个月。
  MonthPoint? get peakIncomeMonth {
    MonthPoint? best;
    for (final MonthPoint m in months) {
      if (m.incomeCents <= 0) continue;
      if (best == null || m.incomeCents > best.incomeCents) best = m;
    }
    return best;
  }

  /// 月均支出，只按有流水的月份平均。
  ///
  /// 【为什么不是除以 12】一月刚开始就来看年度回顾的人，除以 12 会得到
  /// 一个「你每个月只花 300」的假数字。空月份不该进分母。
  int get avgMonthlyExpenseCents {
    final int n = activeMonths;
    if (n == 0) return 0;
    return totalExpenseCents ~/ n;
  }

  bool get isEmpty => totalIncomeCents == 0 && totalExpenseCents == 0;

  /// 计算某一年。
  ///
  /// [categoryNames] 是分类 id → 名字的字典，用来给「最贵的一类」起名；
  /// 传空字典时 [topCategoryName] 会是 null，界面据此省略那一块。
  static YearReview compute(
    List<TransactionModel> transactions, {
    required int year,
    Map<String, String> categoryNames = const <String, String>{},
  }) {
    final int startMs = DateTime(year).millisecondsSinceEpoch;
    final int endMs = DateTime(year + 1).millisecondsSinceEpoch;

    final List<int> income = List<int>.filled(12, 0);
    final List<int> expense = List<int>.filled(12, 0);
    final List<int> counts = List<int>.filled(12, 0);
    final Map<String, int> byCategory = <String, int>{};
    final Set<int> dayKeys = <int>{};
    var totalIncome = 0;
    var totalExpense = 0;

    for (final TransactionModel t in transactions) {
      if (t.date < startMs || t.date >= endMs) continue;
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(t.date);
      final int index = at.month - 1;
      if (index < 0 || index > 11) continue;
      switch (t.type) {
        case TransactionType.income:
          income[index] += t.amountCents;
          counts[index] += 1;
          totalIncome += t.amountCents;
        case TransactionType.expense:
          expense[index] += t.amountCents;
          counts[index] += 1;
          totalExpense += t.amountCents;
          final String key = t.categoryId ?? '';
          byCategory[key] = (byCategory[key] ?? 0) + t.amountCents;
        case TransactionType.transfer:
          continue;
      }
      // 只按「年月日」去重：同一天记三笔算一天。
      dayKeys.add(at.year * 10000 + at.month * 100 + at.day);
    }

    String? topName;
    var topCents = 0;
    for (final MapEntry<String, int> e in byCategory.entries) {
      if (e.value <= topCents) continue;
      final String? name = categoryNames[e.key];
      if (name == null || name.isEmpty) continue;
      topName = name;
      topCents = e.value;
    }

    return YearReview(
      year: year,
      months: <MonthPoint>[
        for (var i = 0; i < 12; i++)
          MonthPoint(
            year: year,
            month: i + 1,
            incomeCents: income[i],
            expenseCents: expense[i],
            count: counts[i],
          ),
      ],
      totalIncomeCents: totalIncome,
      totalExpenseCents: totalExpense,
      daysRecorded: dayKeys.length,
      longestStreakDays: _longestStreak(dayKeys),
      topCategoryName: topName,
      topCategoryCents: topCents,
    );
  }

  /// 最长连续记账天数。
  ///
  /// 【为什么要把日期压成 int 再排序】Set 里的顺序不可依赖；压成
  /// yyyyMMdd 的整数之后，相邻两天相差 1 就是连续，跨月跨年都自动成立
  /// （20251231 + 1 = 20260101 不成立，所以这里按真实日期逐个推进）。
  static int _longestStreak(Set<int> dayKeys) {
    if (dayKeys.isEmpty) return 0;
    final List<DateTime> days = dayKeys
        .map((int k) => DateTime(k ~/ 10000, (k ~/ 100) % 100, k % 100))
        .toList()
      ..sort((DateTime a, DateTime b) => a.compareTo(b));
    var best = 1;
    var run = 1;
    for (var i = 1; i < days.length; i++) {
      final int gap = DateTime(days[i].year, days[i].month, days[i].day)
          .difference(
            DateTime(days[i - 1].year, days[i - 1].month, days[i - 1].day),
          )
          .inDays;
      run = gap == 1 ? run + 1 : 1;
      if (run > best) best = run;
    }
    return best;
  }
}
