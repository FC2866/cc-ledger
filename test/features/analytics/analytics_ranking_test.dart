import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/analytics/domain/analytics_ranking.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 排行聚合的单元测试（V9 一）。
///
/// 这一层是纯函数，四个维度共用同一个函数，所以测试重点不是「能排序」，
/// 而是四条口径：
/// 1. 只算支出，转账一律不计（转账是左口袋到右口袋）；
/// 2. 只算当月，区间左闭右开（月末最后一毫秒不能漏，下月第一毫秒不能算进来）；
/// 3. share 的分母恒为当月总支出，切维度时占比条长度可比；
/// 4. 标签维度会把一笔多标签的流水重复计入各组 —— 这不是 bug，界面上要说明。
void main() {
  final DateTime month = DateTime(2026, 11);

  TransactionModel tx({
    required String id,
    required int amountCents,
    TransactionType type = TransactionType.expense,
    String? categoryId,
    String? projectId,
    String? accountId = 'acc-a',
    List<String> tags = const <String>[],
    DateTime? at,
  }) {
    return TransactionModel(
      id: id,
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      projectId: projectId,
      accountId: accountId,
      tags: tags,
      date: (at ?? DateTime(2026, 11, 15)).millisecondsSinceEpoch,
      createdAt: 1,
      updatedAt: 1,
    );
  }

  group('分类维度', () {
    test('按金额降序，share 按当月总支出算', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 1000, categoryId: 'c-food'),
          tx(id: 'b', amountCents: 5000, categoryId: 'c-taxi'),
          tx(id: 'c', amountCents: 2000, categoryId: 'c-food'),
        ],
        month: month,
        dimension: RankingDimension.category,
      );
      expect(slices, hasLength(2));
      expect(slices.first.key, 'c-taxi');
      expect(slices.first.amountCents, 5000);
      expect(slices.first.count, 1);
      // 5000 / 8000
      expect(slices.first.share, closeTo(0.625, 1e-9));
      expect(slices[1].key, 'c-food');
      expect(slices[1].amountCents, 3000);
      expect(slices[1].count, 2);
      // 3000 / 8000
      expect(slices[1].share, closeTo(0.375, 1e-9));
    });

    test('同额时按 key 排，顺序稳定', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 1000, categoryId: 'c-z'),
          tx(id: 'b', amountCents: 1000, categoryId: 'c-a'),
        ],
        month: month,
        dimension: RankingDimension.category,
      );
      expect(
          slices.map((RankSlice s) => s.key).toList(), <String>['c-a', 'c-z']);
    });

    test('没挂分类的落 null 键，名字走兜底', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[tx(id: 'a', amountCents: 500, categoryId: null)],
        month: month,
        dimension: RankingDimension.category,
      );
      expect(slices.single.key, isNull);
      expect(slices.single.label, '未分类');
      expect(slices.single.id, 'none');
    });
  });

  group('口径', () {
    test('只算支出，收入和转账都不进排行', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 1000, categoryId: 'c-food'),
          tx(
              id: 'b',
              amountCents: 8000,
              type: TransactionType.income,
              categoryId: 'c-salary'),
          tx(
              id: 'c',
              amountCents: 5000,
              type: TransactionType.transfer,
              categoryId: null),
        ],
        month: month,
        dimension: RankingDimension.category,
      );
      expect(slices, hasLength(1));
      expect(slices.single.amountCents, 1000);
      expect(slices.single.share, 1.0);
    });

    test('只算当月：左闭右开', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          // 上个月最后一毫秒
          tx(
              id: 'prev',
              amountCents: 9999,
              categoryId: 'c-old',
              at: DateTime(2026, 10, 31, 23, 59, 59, 999)),
          // 本月第一毫秒
          tx(
              id: 'first',
              amountCents: 100,
              categoryId: 'c-food',
              at: DateTime(2026, 11, 1)),
          // 本月最后一毫秒
          tx(
              id: 'last',
              amountCents: 200,
              categoryId: 'c-food',
              at: DateTime(2026, 11, 30, 23, 59, 59, 999)),
          // 下个月第一毫秒
          tx(
              id: 'next',
              amountCents: 8888,
              categoryId: 'c-new',
              at: DateTime(2026, 12, 1)),
        ],
        month: month,
        dimension: RankingDimension.category,
      );
      expect(slices, hasLength(1));
      expect(slices.single.key, 'c-food');
      expect(slices.single.amountCents, 300);
    });

    test('当月没支出时给空列表（不是一堆 0）', () {
      expect(
        RankingCalculator.rank(
          const <TransactionModel>[],
          month: month,
          dimension: RankingDimension.category,
        ),
        isEmpty,
      );
    });
  });

  group('其他维度', () {
    test('项目维度按 projectId 分组', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 1000, projectId: 'p-1'),
          tx(id: 'b', amountCents: 2500, projectId: 'p-1'),
          tx(id: 'c', amountCents: 500, projectId: null),
        ],
        month: month,
        dimension: RankingDimension.project,
      );
      expect(slices.first.key, 'p-1');
      expect(slices.first.amountCents, 3500);
      expect(slices[1].label, '未归属');
    });

    test('账户维度按 accountId 分组，兜底「无账户」', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 700, accountId: 'acc-a'),
          tx(id: 'b', amountCents: 300, accountId: null),
        ],
        month: month,
        dimension: RankingDimension.account,
      );
      expect(slices.first.key, 'acc-a');
      expect(slices[1].label, '无账户');
    });

    test('标签维度：一笔多标签会被各组分别认领（合计超过总支出）', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 1000, tags: <String>['进货', '摊位']),
          tx(id: 'b', amountCents: 500, tags: <String>['进货']),
        ],
        month: month,
        dimension: RankingDimension.tag,
      );
      final RankSlice jinhuo =
          slices.firstWhere((RankSlice s) => s.key == '进货');
      final RankSlice tanwei =
          slices.firstWhere((RankSlice s) => s.key == '摊位');
      expect(jinhuo.amountCents, 1500);
      expect(jinhuo.count, 2);
      expect(tanwei.amountCents, 1000);
      expect(tanwei.count, 1);
      // 合计 2500 > 当月总支出 1500：这是标签语义，不是 bug。
      expect(jinhuo.amountCents + tanwei.amountCents, greaterThan(1500));
      expect(RankingDimension.tag.doubleCounts, isTrue);
    });

    test('标签维度：没挂标签的落「无标签」', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[tx(id: 'a', amountCents: 400)],
        month: month,
        dimension: RankingDimension.tag,
      );
      expect(slices.single.label, '无标签');
      expect(slices.single.key, isNull);
    });
  });

  group('labelOf / iconKeyOf 注入', () {
    test('调用方给的字典优先，查不到才用兜底', () {
      final List<RankSlice> slices = RankingCalculator.rank(
        <TransactionModel>[
          tx(id: 'a', amountCents: 900, categoryId: 'c-food'),
          tx(id: 'b', amountCents: 100, categoryId: 'c-gone'),
        ],
        month: month,
        dimension: RankingDimension.category,
        labelOf: (String? key) => key == 'c-food' ? '餐饮' : (key ?? '未分类'),
        iconKeyOf: (String? key) => key == 'c-food' ? 'food' : null,
      );
      expect(slices.first.label, '餐饮');
      expect(slices.first.iconKey, 'food');
      // 字典里没有的分类仍然用 id 当名字，不会变成空白行。
      expect(slices[1].label, 'c-gone');
      expect(slices[1].iconKey, isNull);
    });
  });
}
