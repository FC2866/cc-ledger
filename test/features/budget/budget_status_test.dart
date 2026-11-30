import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/budget/domain/budget_status.dart';

/// 预算健康度与快照的纯函数单测。
///
/// 三态门槛是 80%，超支是「已花 > 上限」；这里把边界逐个钉住，
/// 因为一个整数比较写错方向，界面上就是「明明超了还显示绿的」。
void main() {
  group('BudgetHealth.of', () {
    test('上限 <= 0 一律 unset', () {
      expect(BudgetHealth.of(limitCents: 0, spentCents: 0), BudgetHealth.unset);
      expect(
          BudgetHealth.of(limitCents: 0, spentCents: 500), BudgetHealth.unset);
      expect(
          BudgetHealth.of(limitCents: -1, spentCents: 0), BudgetHealth.unset);
    });

    test('没花完且不到八成是 healthy', () {
      expect(BudgetHealth.of(limitCents: 10000, spentCents: 0),
          BudgetHealth.healthy);
      expect(BudgetHealth.of(limitCents: 10000, spentCents: 7999),
          BudgetHealth.healthy);
    });

    test('正好八成进 warning', () {
      expect(BudgetHealth.of(limitCents: 10000, spentCents: 8000),
          BudgetHealth.warning);
      expect(BudgetHealth.of(limitCents: 10000, spentCents: 10000),
          BudgetHealth.warning);
    });

    test('多一分就是 over', () {
      expect(BudgetHealth.of(limitCents: 10000, spentCents: 10001),
          BudgetHealth.over);
    });

    test('整数比较不吃浮点误差', () {
      // 3 分之 2.4 在 double 里是 0.7999999999，用乘法比较则稳定。
      expect(
          BudgetHealth.of(limitCents: 3, spentCents: 2), BudgetHealth.healthy);
      expect(
          BudgetHealth.of(limitCents: 5, spentCents: 4), BudgetHealth.warning);
    });
  });

  group('progressOf', () {
    test('上限 0 时进度是 0', () {
      expect(BudgetHealth.unset.progressOf(limitCents: 0, spentCents: 100), 0);
    });

    test('正常比例保留四位', () {
      expect(
          BudgetHealth.healthy.progressOf(limitCents: 10000, spentCents: 5000),
          0.5);
      expect(
        BudgetHealth.healthy.progressOf(limitCents: 3000, spentCents: 1000),
        0.3333,
      );
    });

    test('超支封顶 1.0', () {
      expect(
          BudgetHealth.over.progressOf(limitCents: 100, spentCents: 500), 1.0);
    });

    test('负数已花夹到 0', () {
      expect(
          BudgetHealth.healthy.progressOf(limitCents: 100, spentCents: -50), 0);
    });
  });

  group('BudgetSnapshot 派生量', () {
    const BudgetSnapshot snap = BudgetSnapshot(
      month: '2026-11',
      limitCents: 100000,
      spentCents: 85000,
      categoryLimits: <String, int>{'c-food': 30000, 'c-car': 10000},
      categorySpent: <String, int>{'c-food': 35000, 'c-car': 2000},
    );

    test('剩余额度带符号', () {
      expect(snap.remainingCents, 15000);
      const BudgetSnapshot over = BudgetSnapshot(
        month: '2026-11',
        limitCents: 100,
        spentCents: 250,
      );
      expect(over.remainingCents, -150);
    });

    test('整体健康度与进度', () {
      expect(snap.health, BudgetHealth.warning);
      expect(snap.progress, 0.85);
    });

    test('分类健康度按各自的额度算', () {
      expect(snap.healthOfCategory('c-food'), BudgetHealth.over);
      expect(snap.healthOfCategory('c-car'), BudgetHealth.healthy);
      expect(snap.healthOfCategory('c-none'), BudgetHealth.unset);
    });

    test('empty 全 0，且没有分类预算', () {
      expect(BudgetSnapshot.empty.health, BudgetHealth.unset);
      expect(BudgetSnapshot.empty.hasCategoryBudgets, isFalse);
      expect(BudgetSnapshot.empty.progress, 0);
    });
  });
}
