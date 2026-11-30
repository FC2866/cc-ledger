import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// ProjectCalculator 的边界契约。
///
/// 纯函数，不碰数据库、不读时钟，所以这里可以直接构造对象穷举边界。
void main() {
  const calculator = ProjectCalculator();

  ProjectModel project(int investmentCents) => ProjectModel(
        id: 'proj-test',
        name: '摆摊',
        initialInvestmentCents: investmentCents,
        createdAt: 0,
      );

  TransactionModel income(int cents) => TransactionModel.createFromCents(
        amountCents: cents,
        type: TransactionType.income,
        projectId: 'proj-test',
        date: 0,
      );

  TransactionModel expense(int cents) => TransactionModel.createFromCents(
        amountCents: cents,
        type: TransactionType.expense,
        projectId: 'proj-test',
        date: 0,
      );

  TransactionModel transfer(int cents) => TransactionModel.createFromCents(
        amountCents: cents,
        type: TransactionType.transfer,
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
        projectId: 'proj-test',
        date: 0,
      );

  group('未回本 + 负收益', () {
    test('只有支出、没有收入：N 为负，进度 0，未回本', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[expense(30000)],
      );

      expect(metrics.incomeCents, 0);
      expect(metrics.expenseCents, 30000);
      expect(metrics.netCents, -30000, reason: 'N = I - E = 0 - 30000');
      expect(metrics.breakEvenGapCents, 130000,
          reason: 'B = 投入 - N = 100000 - (-30000)');
      expect(metrics.remainingToBreakEvenCents, 130000);
      expect(metrics.surplusCents, 0);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, 0.0, reason: '净收益为负时进度钳到 0，不显示负数进度条');
      expect(metrics.roi, 0.0, reason: '未回本时 ROI 返回 0，亏损看 netCents');
    });

    test('收支相抵为零：N = 0，未回本，进度 0', () {
      final metrics = calculator.calculate(
        project: project(50000),
        transactions: <TransactionModel>[income(20000), expense(20000)],
      );

      expect(metrics.netCents, 0);
      expect(metrics.isBreakEven, isFalse, reason: '0 < 50000，还没回本');
      expect(metrics.progress, 0.0);
      expect(metrics.breakEvenGapCents, 50000);
    });
  });

  group('部分回本', () {
    test('净收益是投入的一半：进度 0.5，仍未回本', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[
          income(80000),
          expense(30000),
        ],
      );

      expect(metrics.netCents, 50000);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, closeTo(0.5, 1e-9));
      expect(metrics.remainingToBreakEvenCents, 50000);
      expect(metrics.roi, 0.0);
    });

    test('净收益为 0 但有收入：进度 0（分子为 0）', () {
      final metrics = calculator.calculate(
        project: project(10000),
        transactions: <TransactionModel>[income(5000), expense(5000)],
      );

      expect(metrics.progress, 0.0);
    });

    test('恰好回本的前一分钱：进度接近 1 但未满', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[income(99999)],
      );

      expect(metrics.netCents, 99999);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, closeTo(0.99999, 1e-9));
      expect(metrics.remainingToBreakEvenCents, 1);
    });
  });

  group('恰好回本', () {
    test('N == 投入：isBreakEven 为 true，进度 1.0，ROI 0', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[income(100000)],
      );

      expect(metrics.netCents, 100000);
      expect(metrics.isBreakEven, isTrue, reason: '边界包含等号：N >= 投入');
      expect(metrics.progress, 1.0);
      expect(metrics.breakEvenGapCents, 0);
      expect(metrics.remainingToBreakEvenCents, 0);
      expect(metrics.surplusCents, 0);
      expect(metrics.roi, 0.0, reason: '刚回本时回报率就是 0%');
    });
  });

  group('已回本 + 超额盈利', () {
    test('N 是投入的两倍：ROI 100%，进度封顶 1.0', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[income(200000)],
      );

      expect(metrics.netCents, 200000);
      expect(metrics.isBreakEven, isTrue);
      expect(metrics.progress, 1.0, reason: '进度条不能超过 100%');
      expect(metrics.roi, closeTo(1.0, 1e-9));
      expect(metrics.surplusCents, 100000);
      expect(metrics.breakEvenGapCents, -100000);
    });

    test('N 是投入的三倍：ROI 200%', () {
      final metrics = calculator.calculate(
        project: project(50000),
        transactions: <TransactionModel>[
          income(200000),
          expense(50000),
        ],
      );

      expect(metrics.netCents, 150000);
      expect(metrics.roi, closeTo(2.0, 1e-9));
      expect(metrics.progress, 1.0);
    });

    test('超额盈利但净收益仍低于投入：未回本，ROI 为 0', () {
      // 有利润（I > E），但利润还没填平初始投入。
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: <TransactionModel>[
          income(120000),
          expense(50000),
        ],
      );

      expect(metrics.netCents, 70000);
      expect(metrics.netCents, greaterThan(0), reason: '有利润');
      expect(metrics.isBreakEven, isFalse, reason: '但利润 < 投入');
      expect(metrics.roi, 0.0);
      expect(metrics.progress, closeTo(0.7, 1e-9));
    });
  });

  group('零投入与空数据', () {
    test('初始投入为 0、有收入：视为已回本，进度 100%，ROI 0（不除零）', () {
      final metrics = calculator.calculate(
        project: project(0),
        transactions: <TransactionModel>[income(10000)],
      );

      expect(metrics.isBreakEven, isTrue);
      expect(metrics.progress, 1.0);
      expect(metrics.roi, 0.0, reason: '除零会得到 Infinity，必须挡住');
      expect(metrics.rawRoi, isNull, reason: '零投入的回报率无定义');
    });

    test('初始投入为 0、净收益为负：未回本，进度 0', () {
      final metrics = calculator.calculate(
        project: project(0),
        transactions: <TransactionModel>[expense(10000)],
      );

      expect(metrics.netCents, -10000);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, 0.0);
    });

    test('没有任何交易：全零，进度 0，未回本', () {
      final metrics = calculator.calculate(
        project: project(100000),
        transactions: const <TransactionModel>[],
      );

      expect(metrics.incomeCents, 0);
      expect(metrics.expenseCents, 0);
      expect(metrics.netCents, 0);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, 0.0);
      expect(metrics.breakEvenGapCents, 100000);
    });
  });

  group('转账不计入', () {
    test('转账金额既不进收入也不进支出', () {
      final metrics = calculator.calculate(
        project: project(10000),
        transactions: <TransactionModel>[
          income(5000),
          transfer(999999),
          expense(1000),
        ],
      );

      expect(metrics.incomeCents, 5000);
      expect(metrics.expenseCents, 1000);
      expect(metrics.netCents, 4000, reason: '转账只是账户间搬钱');
    });
  });

  group('批量计算', () {
    test('calculateAll 按 projectId 分组，未出现的项目给零值', () {
      final projects = <ProjectModel>[
        const ProjectModel(
            id: 'p1', name: 'A', initialInvestmentCents: 1000, createdAt: 0),
        const ProjectModel(
            id: 'p2', name: 'B', initialInvestmentCents: 2000, createdAt: 0),
        const ProjectModel(
            id: 'p3', name: 'C', initialInvestmentCents: 3000, createdAt: 0),
      ];
      final transactions = <TransactionModel>[
        TransactionModel.createFromCents(
          amountCents: 1500,
          type: TransactionType.income,
          projectId: 'p1',
          date: 0,
        ),
        TransactionModel.createFromCents(
          amountCents: 300,
          type: TransactionType.expense,
          projectId: 'p2',
          date: 0,
        ),
        // 个人日常流水，不该出现在任何项目里
        TransactionModel.createFromCents(
          amountCents: 7777,
          type: TransactionType.income,
          date: 0,
        ),
      ];

      final result = calculator.calculateAll(
        projects: projects,
        transactions: transactions,
      );

      expect(result.length, 3);
      expect(result['p1']!.netCents, 1500);
      expect(result['p2']!.netCents, -300);
      expect(result['p3']!.netCents, 0);
      expect(result['p3']!.incomeCents, 0, reason: '无流水的项目不能吃到别人的收入');
    });
  });

  group('金额边界', () {
    test('大额（千万级）不溢出、比率正确', () {
      final metrics = calculator.calculate(
        project: project(100000000), // 100 万元
        transactions: <TransactionModel>[income(150000000)], // 150 万元
      );

      expect(metrics.netCents, 150000000);
      expect(metrics.roi, closeTo(0.5, 1e-9));
      expect(metrics.isBreakEven, isTrue);
    });
  });
}
