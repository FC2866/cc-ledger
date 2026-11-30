import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/domain/analytics_ranking.dart';
import 'package:ledger/features/analytics/domain/analytics_span.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

TransactionModel tx({
  required String id,
  required int cents,
  required DateTime at,
  TransactionType type = TransactionType.expense,
  String? categoryId,
}) {
  return TransactionModel.createFromCents(
    id: id,
    amountCents: cents,
    type: type,
    categoryId: categoryId,
    accountId: 'acc-a',
    date: at.millisecondsSinceEpoch,
    nowMs: at.millisecondsSinceEpoch,
  );
}

void main() {
  group('口径枚举', () {
    test('默认是月，未知值也落回月', () {
      expect(AnalyticsSpan.fromValue(null), AnalyticsSpan.month);
      expect(AnalyticsSpan.fromValue('nope'), AnalyticsSpan.month);
      expect(AnalyticsSpan.fromValue('year'), AnalyticsSpan.year);
    });

    test('两档的标签就是「月」「年」', () {
      expect(AnalyticsSpan.month.label, '月');
      expect(AnalyticsSpan.year.label, '年');
    });
  });

  group('月份钳制', () {
    final DateTime now = DateTime(2026, 12, 3);

    test('未来月份收到当月', () {
      expect(
        clampToMonth(DateTime(2027, 5), now: now),
        DateTime(2026, 12),
      );
    });

    test('过去月份原样保留（只保留年月）', () {
      expect(
        clampToMonth(DateTime(2024, 3, 19), now: now),
        DateTime(2024, 3),
      );
    });

    test('早于 1970 的收到底', () {
      expect(clampToMonth(DateTime(1930), now: now), DateTime(1970));
    });

    test('年份同样只向后钳', () {
      expect(clampToYear(2030, now: now), 2026);
      expect(clampToYear(2023, now: now), 2023);
      expect(clampToYear(1900, now: now), 1970);
    });
  });

  group('年口径逐月趋势', () {
    test('今年只排到当月，历史年排满 12 个月', () {
      final List<MonthPoint> thisYear = Analytics.yearlyMonths(
          const <TransactionModel>[],
          year: 2026, now: DateTime(2026, 12, 3));
      expect(thisYear.length, 12);
      expect(thisYear.first.month, 1);
      expect(thisYear.last.month, 12);

      final List<MonthPoint> midYear = Analytics.yearlyMonths(
          const <TransactionModel>[],
          year: 2026, now: DateTime(2026, 7, 9));
      expect(midYear.length, 7);
      expect(midYear.last.month, 7);

      final List<MonthPoint> past = Analytics.yearlyMonths(
          const <TransactionModel>[],
          year: 2024, now: DateTime(2026, 12, 3));
      expect(past.length, 12);
    });

    test('只统计当年，跨年的流水不进格', () {
      final List<TransactionModel> rows = <TransactionModel>[
        tx(id: 'a', cents: 1000, at: DateTime(2025, 2, 3)),
        tx(id: 'b', cents: 2000, at: DateTime(2025, 2, 20)),
        tx(id: 'c', cents: 500, at: DateTime(2026, 1, 1)),
      ];
      final List<MonthPoint> points =
          Analytics.yearlyMonths(rows, year: 2025, now: DateTime(2026, 12, 3));
      expect(points[1].expenseCents, 3000);
      expect(points[1].count, 2);
      expect(
        points.fold<int>(0, (int s, MonthPoint p) => s + p.expenseCents),
        3000,
      );
    });

    test('转账不计入，收入与支出分列', () {
      final List<TransactionModel> rows = <TransactionModel>[
        tx(
            id: 'a',
            cents: 800,
            at: DateTime(2025, 4, 2),
            type: TransactionType.income),
        tx(id: 'b', cents: 300, at: DateTime(2025, 4, 3)),
        tx(
            id: 'c',
            cents: 999,
            at: DateTime(2025, 4, 4),
            type: TransactionType.transfer),
      ];
      final List<MonthPoint> points =
          Analytics.yearlyMonths(rows, year: 2025, now: DateTime(2026, 12, 3));
      expect(points[3].incomeCents, 800);
      expect(points[3].expenseCents, 300);
      expect(points[3].count, 2);
    });
  });

  group('年口径对比', () {
    final List<TransactionModel> rows = <TransactionModel>[
      tx(
          id: 'a',
          cents: 5000,
          at: DateTime(2025, 6, 1),
          type: TransactionType.income),
      tx(id: 'b', cents: 2000, at: DateTime(2025, 6, 2)),
      tx(
          id: 'c',
          cents: 9000,
          at: DateTime(2026, 1, 5),
          type: TransactionType.income),
      tx(id: 'd', cents: 4000, at: DateTime(2026, 11, 5)),
    ];

    test('今年与去年各自汇总', () {
      final MonthComparison c = Analytics.compareYears(rows, year: 2026);
      expect(c.current.incomeCents, 9000);
      expect(c.current.expenseCents, 4000);
      expect(c.previous.incomeCents, 5000);
      expect(c.previous.expenseCents, 2000);
      expect(c.current.netCents, 5000);
    });

    test('去年为 0 时比率是 null 而不是无穷', () {
      final MonthComparison c = Analytics.compareYears(rows, year: 2024);
      expect(c.current.count, 0);
      expect(c.expenseRate, isNull);
      expect(Analytics.rateText(c.expenseRate), '上月无数据');
    });
  });

  group('年口径排行', () {
    test('按整年窗口分组，不是只算一个月', () {
      final List<TransactionModel> rows = <TransactionModel>[
        tx(id: 'a', cents: 1000, at: DateTime(2025, 1, 10), categoryId: 'c-a'),
        tx(id: 'b', cents: 2000, at: DateTime(2025, 12, 10), categoryId: 'c-a'),
        tx(id: 'c', cents: 500, at: DateTime(2025, 6, 10), categoryId: 'c-b'),
        // 次年那笔必须落在窗口外
        tx(id: 'd', cents: 9999, at: DateTime(2026, 1, 1), categoryId: 'c-a'),
      ];
      final List<RankSlice> slices = RankingCalculator.rank(
        rows,
        year: 2025,
        dimension: RankingDimension.category,
      );
      expect(slices.length, 2);
      expect(slices.first.key, 'c-a');
      expect(slices.first.amountCents, 3000);
      expect(slices.first.count, 2);
      expect(slices.last.amountCents, 500);
    });

    test('月口径与年口径在同一批数据上给出不同结果', () {
      final List<TransactionModel> rows = <TransactionModel>[
        tx(id: 'a', cents: 1000, at: DateTime(2025, 1, 10), categoryId: 'c-a'),
        tx(id: 'b', cents: 2000, at: DateTime(2025, 12, 10), categoryId: 'c-a'),
      ];
      final List<RankSlice> byMonth = RankingCalculator.rank(
        rows,
        month: DateTime(2025, 1),
        dimension: RankingDimension.category,
      );
      final List<RankSlice> byYear = RankingCalculator.rank(
        rows,
        year: 2025,
        dimension: RankingDimension.category,
      );
      expect(byMonth.single.amountCents, 1000);
      expect(byYear.single.amountCents, 3000);
    });
  });
}
