import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

TransactionModel _tx(
  int cents,
  TransactionType type,
  DateTime at, {
  String? categoryId,
  String? id,
}) {
  return TransactionModel.createFromCents(
    amountCents: cents,
    type: type,
    categoryId: categoryId,
    date: at.millisecondsSinceEpoch,
    id: id,
    nowMs: at.millisecondsSinceEpoch,
  );
}

/// 复盘统计（指令 22 三①）的契约。
///
/// 纯函数，所以「图表画得对不对」在这里穷举，不必挂 Widget。
/// 重点是三件容易错的事：空月补 0、转账不进收支、分母为 0 时变化率是 null。
void main() {
  group('月度趋势', () {
    test('返回 N 个点，从旧到新，没有流水的月份补 0', () {
      final List<MonthPoint> points = Analytics.monthlyTrend(
        <TransactionModel>[
          _tx(10000, TransactionType.expense, DateTime(2026, 11, 5)),
        ],
        endMonth: DateTime(2026, 11, 1),
        months: 3,
      );

      expect(points.length, 3);
      expect(points.map((MonthPoint p) => p.month).toList(), <int>[9, 10, 11]);
      expect(points[0].isEmpty, isTrue);
      expect(points[1].isEmpty, isTrue);
      expect(points[2].expenseCents, 10000);
      expect(points[2].incomeCents, 0);
      expect(points[2].netCents, -10000);
      expect(points[2].count, 1);
    });

    test('跨年也连续：11、12、1 月', () {
      final List<MonthPoint> points = Analytics.monthlyTrend(
        const <TransactionModel>[],
        endMonth: DateTime(2027, 1, 1),
        months: 3,
      );
      expect(points.map((MonthPoint p) => p.year).toList(),
          <int>[2026, 2026, 2027]);
      expect(points.map((MonthPoint p) => p.month).toList(), <int>[11, 12, 1]);
    });

    test('转账不计入收支，也不计笔数', () {
      final List<MonthPoint> points = Analytics.monthlyTrend(
        <TransactionModel>[
          _tx(5000, TransactionType.transfer, DateTime(2026, 11, 3)),
        ],
        endMonth: DateTime(2026, 11, 1),
        months: 1,
      );
      expect(points.single.incomeCents, 0);
      expect(points.single.expenseCents, 0);
      expect(points.single.count, 0);
    });

    test('月末 23:59 属本月，下月 1 日 0 点属下月', () {
      final List<MonthPoint> points = Analytics.monthlyTrend(
        <TransactionModel>[
          _tx(100, TransactionType.expense, DateTime(2026, 11, 30, 23, 59)),
          _tx(200, TransactionType.expense, DateTime(2026, 12, 1)),
        ],
        endMonth: DateTime(2026, 12, 1),
        months: 2,
      );
      expect(points[0].expenseCents, 100);
      expect(points[1].expenseCents, 200);
    });

    test('months 传 0 或负数时至少返回一个点', () {
      final List<MonthPoint> points = Analytics.monthlyTrend(
        const <TransactionModel>[],
        endMonth: DateTime(2026, 11, 1),
        months: 0,
      );
      expect(points.length, 1);
      expect(points.single.month, 11);
    });
  });

  group('本月 vs 上月', () {
    test('上月没有收入时变化率是 null，而不是 0% 或 Infinity', () {
      final MonthComparison cmp = Analytics.compareMonths(
        <TransactionModel>[
          _tx(10000, TransactionType.income, DateTime(2026, 11, 5)),
        ],
        month: DateTime(2026, 11, 1),
      );
      expect(cmp.previous.incomeCents, 0);
      expect(cmp.incomeRate, isNull, reason: '分母为 0 的变化率没有意义');
      expect(Analytics.rateText(cmp.incomeRate), '上月无数据');
    });

    test('支出涨 50%：delta 与 rate 都对得上，文案带正号', () {
      final MonthComparison cmp = Analytics.compareMonths(
        <TransactionModel>[
          _tx(10000, TransactionType.expense, DateTime(2026, 10, 5)),
          _tx(15000, TransactionType.expense, DateTime(2026, 11, 5)),
        ],
        month: DateTime(2026, 11, 1),
      );
      expect(cmp.previous.expenseCents, 10000);
      expect(cmp.current.expenseCents, 15000);
      expect(cmp.expenseDeltaCents, 5000);
      expect(cmp.expenseRate, closeTo(0.5, 1e-9));
      expect(Analytics.rateText(cmp.expenseRate), '+50.0%');
    });

    test('支出下降时文案带负号', () {
      final MonthComparison cmp = Analytics.compareMonths(
        <TransactionModel>[
          _tx(10000, TransactionType.expense, DateTime(2026, 10, 5)),
          _tx(8000, TransactionType.expense, DateTime(2026, 11, 5)),
        ],
        month: DateTime(2026, 11, 1),
      );
      expect(Analytics.rateText(cmp.expenseRate), '-20.0%');
      // 净收益是「收入 − 支出」：上月 −10000、本月 −8000，
      // 支出降了 2000，亏损就少了 2000，所以 netDelta 是 +2000。
      expect(cmp.netDeltaCents, 2000);
    });
  });

  group('分类排行', () {
    test('按金额从大到小，占比合计为 1', () {
      final List<CategorySlice> slices = Analytics.categoryBreakdown(
        <TransactionModel>[
          _tx(3000, TransactionType.expense, DateTime(2026, 11, 1),
              categoryId: 'cat-a'),
          _tx(1000, TransactionType.expense, DateTime(2026, 11, 2),
              categoryId: 'cat-b'),
          _tx(6000, TransactionType.expense, DateTime(2026, 11, 3),
              categoryId: 'cat-a'),
        ],
        month: DateTime(2026, 11, 1),
      );

      expect(slices.length, 2);
      expect(slices[0].categoryId, 'cat-a');
      expect(slices[0].amountCents, 9000);
      expect(slices[0].count, 2);
      expect(slices[0].share, closeTo(0.9, 1e-9));
      expect(slices[1].share, closeTo(0.1, 1e-9));
      expect(slices.fold<double>(0, (double s, CategorySlice x) => s + x.share),
          closeTo(1.0, 1e-9));
    });

    test('只统计指定月份与指定类型', () {
      final List<CategorySlice> slices = Analytics.categoryBreakdown(
        <TransactionModel>[
          _tx(1000, TransactionType.expense, DateTime(2026, 11, 1),
              categoryId: 'cat-a'),
          _tx(2000, TransactionType.income, DateTime(2026, 11, 1),
              categoryId: 'cat-b'),
          _tx(4000, TransactionType.expense, DateTime(2026, 10, 1),
              categoryId: 'cat-c'),
        ],
        month: DateTime(2026, 11, 1),
        type: TransactionType.income,
      );

      expect(slices.length, 1);
      expect(slices.single.categoryId, 'cat-b');
      expect(slices.single.amountCents, 2000);
    });

    test('转账没有分类占比，直接返回空', () {
      final List<CategorySlice> slices = Analytics.categoryBreakdown(
        <TransactionModel>[
          _tx(1000, TransactionType.transfer, DateTime(2026, 11, 1)),
        ],
        month: DateTime(2026, 11, 1),
        type: TransactionType.transfer,
      );
      expect(slices, isEmpty);
    });

    test('金额相同按 id 稳定排序，刷新不会来回跳', () {
      final List<CategorySlice> slices = Analytics.categoryBreakdown(
        <TransactionModel>[
          _tx(1000, TransactionType.expense, DateTime(2026, 11, 1),
              categoryId: 'cat-z'),
          _tx(1000, TransactionType.expense, DateTime(2026, 11, 2),
              categoryId: 'cat-a'),
        ],
        month: DateTime(2026, 11, 1),
      );
      expect(slices.map((CategorySlice s) => s.categoryId).toList(),
          <String>['cat-a', 'cat-z']);
    });

    test('本月没有任何支出时返回空而不是除零', () {
      expect(
        Analytics.categoryBreakdown(const <TransactionModel>[],
            month: DateTime(2026, 11, 1)),
        isEmpty,
      );
    });
  });
}
