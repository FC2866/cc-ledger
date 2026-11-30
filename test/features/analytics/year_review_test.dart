import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/domain/year_review.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 年度回顾的口径（V14 / P3-1）。
///
/// 这个类不做 IO、不读时钟，所以每条都能用构造出来的流水直接验：
/// 只要输入固定，任何一天跑出来的结果都一样。
void main() {
  /// 造一笔指定年月日的流水。时分固定成中午，避免落在日界线上。
  TransactionModel tx({
    required int year,
    required int month,
    required int day,
    required int cents,
    TransactionType type = TransactionType.expense,
    String? categoryId,
  }) {
    final DateTime at = DateTime(year, month, day, 12);
    return TransactionModel(
      id: 'id-' +
          year.toString() +
          month.toString() +
          day.toString() +
          cents.toString(),
      amountCents: cents,
      type: type,
      categoryId: categoryId,
      date: at.millisecondsSinceEpoch,
      createdAt: at.millisecondsSinceEpoch,
      updatedAt: at.millisecondsSinceEpoch,
    );
  }

  group('月份归集', () {
    test('没有流水的月份补 0，且一定是十二项', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[tx(year: 2025, month: 3, day: 8, cents: 5000)],
        year: 2025,
      );
      expect(review.months.length, 12);
      expect(review.months[2].expenseCents, 5000);
      // 空月份不是「不存在」，是「这个月一笔没有」—— 柱状图要能画出空柱。
      expect(review.months[0].isEmpty, isTrue);
      expect(review.months[0].expenseCents, 0);
    });

    test('跨年边界的流水不串年', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          // 上一年最后一天 23:59 的那一笔，属于 2024，不属于 2025。
          tx(year: 2024, month: 12, day: 31, cents: 999),
          tx(year: 2025, month: 1, day: 1, cents: 100),
        ],
        year: 2025,
      );
      expect(review.totalExpenseCents, 100);
      expect(review.months[11].expenseCents, 0);
      expect(review.months[0].expenseCents, 100);
    });

    test('转账不计入收支，但也不算进「记了账的天数」之外的东西', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 5, day: 6, cents: 8000),
          tx(
            year: 2025,
            month: 5,
            day: 6,
            cents: 8000,
            type: TransactionType.transfer,
          ),
        ],
        year: 2025,
      );
      // 转账是「左口袋到右口袋」，进收入或支出都会凭空造出一笔钱。
      expect(review.totalExpenseCents, 8000);
      expect(review.totalIncomeCents, 0);
      // 同一天的两笔只算一天。
      expect(review.daysRecorded, 1);
    });
  });

  group('平均与峰值', () {
    test('月均只除以有流水的月份，不是除以 12', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 1, day: 5, cents: 1000),
          tx(year: 2025, month: 2, day: 5, cents: 3000),
        ],
        year: 2025,
      );
      // 4000 / 2 = 2000，而不是 4000 / 12 = 333。
      expect(review.activeMonths, 2);
      expect(review.avgMonthlyExpenseCents, 2000);
    });

    test('一笔都没有时月均是 0 而不是除零', () {
      final YearReview review =
          YearReview.compute(const <TransactionModel>[], year: 2025);
      expect(review.isEmpty, isTrue);
      expect(review.activeMonths, 0);
      expect(review.avgMonthlyExpenseCents, 0);
      expect(review.peakExpenseMonth, isNull);
      expect(review.peakIncomeMonth, isNull);
    });

    test('峰值月取金额最大的那个，收入支出各算各的', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 4, day: 1, cents: 5000),
          tx(year: 2025, month: 7, day: 1, cents: 9000),
          tx(
            year: 2025,
            month: 8,
            day: 1,
            cents: 20000,
            type: TransactionType.income,
          ),
        ],
        year: 2025,
      );
      expect(review.peakExpenseMonth!.month, 7);
      expect(review.peakIncomeMonth!.month, 8);
      expect(review.netCents, 20000 - 14000);
    });
  });

  group('连续记账天数', () {
    test('跨月连续不断', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 1, day: 30, cents: 100),
          tx(year: 2025, month: 1, day: 31, cents: 100),
          tx(year: 2025, month: 2, day: 1, cents: 100),
          tx(year: 2025, month: 2, day: 2, cents: 100),
          // 断一天之后再记三天，最长仍然是 4。
          tx(year: 2025, month: 2, day: 5, cents: 100),
          tx(year: 2025, month: 2, day: 6, cents: 100),
          tx(year: 2025, month: 2, day: 7, cents: 100),
        ],
        year: 2025,
      );
      expect(review.longestStreakDays, 4);
      expect(review.daysRecorded, 7);
    });

    test('同一天记多笔只算一天', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 6, day: 1, cents: 100),
          tx(year: 2025, month: 6, day: 1, cents: 200),
          tx(year: 2025, month: 6, day: 1, cents: 300),
        ],
        year: 2025,
      );
      expect(review.daysRecorded, 1);
      expect(review.longestStreakDays, 1);
    });
  });

  group('最贵的一类', () {
    test('只统计支出，且要有分类名', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 3, day: 1, cents: 4000, categoryId: 'cat-food'),
          tx(year: 2025, month: 3, day: 2, cents: 9000, categoryId: 'cat-shop'),
          // 收入金额更大，但不该抢走「最花钱的一类」。
          tx(
            year: 2025,
            month: 3,
            day: 3,
            cents: 90000,
            type: TransactionType.income,
            categoryId: 'cat-salary',
          ),
        ],
        year: 2025,
        categoryNames: const <String, String>{
          'cat-food': '餐饮',
          'cat-shop': '购物',
          'cat-salary': '工资',
        },
      );
      expect(review.topCategoryName, '购物');
      expect(review.topCategoryCents, 9000);
    });

    test('分类字典缺名字时留空，界面据此省略那一行', () {
      final YearReview review = YearReview.compute(
        <TransactionModel>[
          tx(year: 2025, month: 3, day: 1, cents: 4000, categoryId: 'cat-gone'),
        ],
        year: 2025,
      );
      // 已删除分类的历史流水仍然算进总支出，只是没法起名 ——
      // 编一个「未知分类」出来比不显示更糟。
      expect(review.totalExpenseCents, 4000);
      expect(review.topCategoryName, isNull);
      expect(review.topCategoryCents, 0);
    });
  });

  test('月份数据与 MonthPoint 的语义对齐（空月 count 为 0）', () {
    final YearReview review = YearReview.compute(
      <TransactionModel>[tx(year: 2025, month: 9, day: 9, cents: 700)],
      year: 2025,
    );
    final MonthPoint september = review.months[8];
    expect(september.year, 2025);
    expect(september.month, 9);
    expect(september.count, 1);
    expect(september.isEmpty, isFalse);
  });
}
