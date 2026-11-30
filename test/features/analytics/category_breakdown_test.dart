import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/analytics/domain/category_breakdown.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 构成图的域层：窗口换算 + 分组截断。
///
/// 这里全是纯函数，所以能穷举「跨月的那一周」「只花了一类的月份」
/// 「同一类记了十几笔」这些在 UI 上很难构造的形状。
void main() {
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
      accountId: 'acc',
      date: at.millisecondsSinceEpoch,
    );
  }

  CategoryModel cat(String id, String name, {String? icon}) {
    return CategoryModel(
      id: id,
      name: name,
      type: CategoryType.expense,
      icon: icon,
      sortOrder: 0,
    );
  }

  group('窗口换算', () {
    test('周从周一起：周三锚点算出来的起点是同一个周一', () {
      // 2026-12-03 是周四。
      final DateTime start =
          breakdownWindowStart(DateTime(2026, 12, 3), BreakdownScale.week);
      expect(start, DateTime(2026, 11, 30));
      expect(start.weekday, DateTime.monday);
    });

    test('周日仍然属于当周，不会滑到下一周', () {
      // 2026-12-06 是周日 —— 按「周日开头」算的话这里会跳到 12-07。
      final DateTime start =
          breakdownWindowStart(DateTime(2026, 12, 6), BreakdownScale.week);
      expect(start, DateTime(2026, 11, 30));
    });

    test('窗口终点是左闭右开，跨年也能进位', () {
      expect(
        breakdownWindowEnd(DateTime(2026, 12, 1), BreakdownScale.month),
        DateTime(2027, 1, 1),
      );
      expect(
        breakdownWindowEnd(DateTime(2026, 12, 1), BreakdownScale.year),
        DateTime(2027, 1, 1),
      );
      expect(
        breakdownWindowEnd(DateTime(2026, 12, 28), BreakdownScale.week),
        DateTime(2027, 1, 4),
      );
    });

    test('窗口标签写清是哪一段，别让人拿一周的构成比一整个月', () {
      expect(
        breakdownWindowLabel(DateTime(2026, 12, 3), BreakdownScale.day),
        '12 月 3 日 · 周四',
      );
      expect(
        breakdownWindowLabel(DateTime(2026, 11, 30), BreakdownScale.week),
        '11 月 30 日 – 12 月 6 日',
      );
      expect(
        breakdownWindowLabel(DateTime(2026, 12, 1), BreakdownScale.month),
        '2026 年 12 月',
      );
      expect(
        breakdownWindowLabel(DateTime(2026, 1, 1), BreakdownScale.year),
        '2026 年',
      );
    });
  });

  group('分组', () {
    test('窗口外的行不进任何一瓣', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(
              id: 'a',
              cents: 1000,
              at: DateTime(2026, 11, 30, 23),
              categoryId: 'c1'),
          tx(
              id: 'b',
              cents: 2000,
              at: DateTime(2026, 12, 1, 0),
              categoryId: 'c1'),
          tx(
              id: 'c',
              cents: 4000,
              at: DateTime(2026, 12, 31, 23, 59),
              categoryId: 'c2'),
          tx(id: 'd', cents: 8000, at: DateTime(2027, 1, 1), categoryId: 'c2'),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.totalCents, 6000);
      expect(r.count, 2);
    });

    test('转账不计入构成：钱从左口袋到右口袋，不是花掉了', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(id: 'a', cents: 1000, at: DateTime(2026, 12, 2), categoryId: 'c1'),
          tx(
            id: 'b',
            cents: 5000,
            at: DateTime(2026, 12, 2),
            type: TransactionType.transfer,
          ),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.totalCents, 1000);
      expect(r.slices.length, 1);
    });

    test('同额按 key 排，两次渲染的配色顺序一致', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(
              id: 'a',
              cents: 1000,
              at: DateTime(2026, 12, 2),
              categoryId: 'c-z'),
          tx(
              id: 'b',
              cents: 1000,
              at: DateTime(2026, 12, 2),
              categoryId: 'c-a'),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.slices.map((BreakdownSlice s) => s.key).toList(),
          <String>['c-a', 'c-z']);
    });

    test('超过上限时合并成「其他 N 类」，总额仍然守恒', () {
      final List<TransactionModel> rows = <TransactionModel>[
        for (int i = 0; i < 10; i += 1)
          tx(
            id: 't$i',
            cents: 1000 * (10 - i),
            at: DateTime(2026, 12, 2),
            categoryId: 'c$i',
          ),
      ];
      final BreakdownResult r = BreakdownCalculator.compute(
        rows,
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      // 6 瓣 = 5 个真类 + 1 个「其他 5 类」。
      expect(r.slices.length, 6);
      expect(r.slices.last.isOther, isTrue);
      expect(r.slices.last.label, '其他 5 类');
      final int sum = r.slices.fold<int>(
        0,
        (int acc, BreakdownSlice s) => acc + s.amountCents,
      );
      expect(sum, r.totalCents);
      // 占比之和必须回到 1，否则图例与环的读数会不一致。
      final double shares = r.slices.fold<double>(
        0,
        (double acc, BreakdownSlice s) => acc + s.share,
      );
      expect(shares, closeTo(1.0, 1e-9));
    });

    test('分类被删掉时不显示裸 id，退回「已删除分类」', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(
              id: 'a',
              cents: 1000,
              at: DateTime(2026, 12, 2),
              categoryId: 'gone'),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.slices.single.label, '已删除分类');
    });

    test('有分类字典时用真名与图标', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(id: 'a', cents: 3000, at: DateTime(2026, 12, 2), categoryId: 'c1'),
          tx(id: 'b', cents: 1000, at: DateTime(2026, 12, 2), categoryId: 'c1'),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
        categories: <String, CategoryModel>{
          'c1': cat('c1', '餐饮', icon: 'restaurant'),
        },
      );
      final BreakdownSlice s = r.slices.single;
      expect(s.label, '餐饮');
      expect(s.iconKey, 'restaurant');
      expect(s.amountCents, 4000);
      expect(s.count, 2);
      expect(s.share, 1.0);
    });

    test('没有分类的流水归到「未分类」，id 是 none', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        <TransactionModel>[
          tx(id: 'a', cents: 1000, at: DateTime(2026, 12, 2)),
        ],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.slices.single.label, '未分类');
      expect(r.slices.single.id, 'none');
    });

    test('窗口内一笔都没有时是空结果，但窗口本身还在', () {
      final BreakdownResult r = BreakdownCalculator.compute(
        const <TransactionModel>[],
        anchor: DateTime(2026, 12, 15),
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(r.isEmpty, isTrue);
      expect(r.totalCents, 0);
      expect(r.windowLabel, '2026 年 12 月');
    });
  });
}
