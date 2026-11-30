import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 预算与利润目标（指令 22 三③）的纯函数契约。
///
/// 这一段没有数据库、没有时钟，全部边界都能穷举，所以边界就全测了：
/// 0 表示「没设」、超支要能表达、进度条不能画出负数。
ProjectMetrics _metrics({
  int incomeCents = 0,
  int expenseCents = 0,
  int initialInvestmentCents = 0,
  int budgetCents = 0,
  int profitTargetCents = 0,
}) =>
    ProjectMetrics(
      projectId: 'p',
      incomeCents: incomeCents,
      expenseCents: expenseCents,
      initialInvestmentCents: initialInvestmentCents,
      budgetCents: budgetCents,
      profitTargetCents: profitTargetCents,
    );

void main() {
  group('预算', () {
    test('没设预算（0）时所有预算指标都是「无」', () {
      final ProjectMetrics m = _metrics(expenseCents: 99999);
      expect(m.hasBudget, isFalse);
      expect(m.budgetRemainingCents, 0);
      expect(m.budgetUsage, 0.0);
      expect(m.isOverBudget, isFalse);
      expect(m.isNearBudget, isFalse);
    });

    test('花了一半：进度 0.5，剩一半', () {
      final ProjectMetrics m =
          _metrics(expenseCents: 50000, budgetCents: 100000);
      expect(m.hasBudget, isTrue);
      expect(m.budgetUsage, 0.5);
      expect(m.budgetRemainingCents, 50000);
      expect(m.isOverBudget, isFalse);
      expect(m.isNearBudget, isFalse);
    });

    test('花到 80% 就进入「接近上限」，UI 该换警示色', () {
      expect(_metrics(expenseCents: 79999, budgetCents: 100000).isNearBudget,
          isFalse);
      expect(_metrics(expenseCents: 80000, budgetCents: 100000).isNearBudget,
          isTrue);
    });

    test('超支：剩余为负、进度封顶 1.0，事实靠文案不靠条长', () {
      final ProjectMetrics m =
          _metrics(expenseCents: 130000, budgetCents: 100000);
      expect(m.isOverBudget, isTrue);
      expect(m.isNearBudget, isFalse, reason: '超支之后不再算「接近」');
      expect(m.budgetRemainingCents, -30000);
      expect(m.budgetUsage, 1.0);
    });

    test('一分钱没花：进度 0 而不是除零', () {
      final ProjectMetrics m = _metrics(budgetCents: 100000);
      expect(m.budgetUsage, 0.0);
      expect(m.budgetRemainingCents, 100000);
    });
  });

  group('利润目标', () {
    test('没设目标（0）时所有目标指标都是「无」', () {
      final ProjectMetrics m = _metrics(incomeCents: 99999);
      expect(m.hasProfitTarget, isFalse);
      expect(m.remainingToProfitTargetCents, 0);
      expect(m.profitProgress, 0.0);
      expect(m.isProfitReached, isFalse);
    });

    test('净收益没到目标：还差多少算得对', () {
      // 净收益 = 30000 - 10000 = 20000，目标 50000 → 还差 30000
      final ProjectMetrics m = _metrics(
        incomeCents: 30000,
        expenseCents: 10000,
        profitTargetCents: 50000,
      );
      expect(m.netCents, 20000);
      expect(m.remainingToProfitTargetCents, 30000);
      expect(m.isProfitReached, isFalse);
      expect(m.profitProgress, closeTo(0.4, 1e-9));
    });

    test('刚好达成也算达成，差额归零', () {
      final ProjectMetrics m = _metrics(
        incomeCents: 60000,
        expenseCents: 10000,
        profitTargetCents: 50000,
      );
      expect(m.netCents, 50000);
      expect(m.isProfitReached, isTrue);
      expect(m.remainingToProfitTargetCents, 0);
      expect(m.profitProgress, 1.0);
    });

    test('超额完成：进度封顶 1.0，不会画出 150% 的条', () {
      final ProjectMetrics m = _metrics(
        incomeCents: 100000,
        expenseCents: 10000,
        profitTargetCents: 50000,
      );
      expect(m.isProfitReached, isTrue);
      expect(m.profitProgress, 1.0);
    });

    test('还在亏钱：进度 0，不显示负条', () {
      final ProjectMetrics m = _metrics(
        incomeCents: 1000,
        expenseCents: 5000,
        profitTargetCents: 50000,
      );
      expect(m.netCents, -4000);
      expect(m.profitProgress, 0.0);
      expect(m.remainingToProfitTargetCents, 54000);
    });
  });

  group('与回本口径共存', () {
    test('预算与回本互不干扰：超预算不代表没回本', () {
      final ProjectMetrics m = _metrics(
        incomeCents: 500000,
        expenseCents: 200000,
        initialInvestmentCents: 100000,
        budgetCents: 150000,
      );
      expect(m.isOverBudget, isTrue);
      expect(m.isBreakEven, isTrue, reason: '净收益 30 万 > 初始投入 10 万');
      expect(m.roi, closeTo(2.0, 1e-9));
    });

    test('calculate 跳过转账，只算经营收支', () {
      final ProjectModel project = const ProjectModel(
        id: 'p1',
        name: '摆摊',
        initialInvestmentCents: 100000,
        budgetCents: 50000,
        profitTargetCents: 20000,
        createdAt: 1,
      );
      final List<TransactionModel> rows = <TransactionModel>[
        TransactionModel.createFromCents(
            amountCents: 30000,
            type: TransactionType.income,
            date: 1000,
            id: 't1'),
        TransactionModel.createFromCents(
            amountCents: 10000,
            type: TransactionType.expense,
            date: 1001,
            id: 't2'),
        TransactionModel.createFromCents(
            amountCents: 999999,
            type: TransactionType.transfer,
            date: 1002,
            id: 't3'),
      ];

      final ProjectMetrics m = const ProjectCalculator()
          .calculate(project: project, transactions: rows);
      expect(m.incomeCents, 30000);
      expect(m.expenseCents, 10000, reason: '转账不算支出');
      expect(m.budgetCents, 50000, reason: '预算从项目带过来');
      expect(m.profitTargetCents, 20000);
      expect(m.budgetUsage, closeTo(0.2, 1e-9));
    });
  });
}
