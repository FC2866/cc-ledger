import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 日维度看板的数据来源（指令 23 一②）。
///
/// 这里钉住三件事：
/// 1. 窗口恒为 14 天，且**补零**——中间没花钱的那天也要有一根 0 高的柱子，
///    否则柱子数会随「有几天没记账」浮动，看上去像图坏了；
/// 2. 转账不算投入也不算收入（自己账户之间挪钱不是经营行为）；
/// 3. 跨月、跨年边界靠日历运算，不用「毫秒减 86400000」——
///    那种写法在夏令时地区会偏一小时，落到前一天。
int _ms(int year, int month, int day, [int hour = 12]) =>
    DateTime(year, month, day, hour).millisecondsSinceEpoch;

ProjectModel _project({BreakEvenBasis basis = BreakEvenBasis.fixed}) {
  return ProjectModel.create(
    name: '市集摆摊',
    initialInvestment: 500,
    breakEvenBasis: basis,
    id: 'p1',
    nowMs: _ms(2026, 11, 1),
  );
}

TransactionModel _tx({
  required int amountCents,
  required TransactionType type,
  required int when,
  String? projectId = 'p1',
  String? accountId = 'a1',
  String? targetAccountId,
}) {
  return TransactionModel.createFromCents(
    amountCents: amountCents,
    type: type,
    accountId: accountId,
    targetAccountId: targetAccountId,
    projectId: projectId,
    date: when,
    nowMs: when,
  );
}

void main() {
  group('dailyPoints 窗口', () {
    test('没有任何流水时仍然是 14 个点，全部为空', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: const <TransactionModel>[],
        nowMs: _ms(2026, 11, 29),
      );

      expect(metrics.dailyPoints.length, ProjectCalculator.dailyWindow);
      expect(metrics.dailyPoints.every((ProjectDailyPoint p) => p.isEmpty),
          isTrue);
      expect(metrics.todayStartMs, _ms(2026, 11, 29, 0));
    });

    test('最后一个点是今天，往前依次递减一天', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: const <TransactionModel>[],
        nowMs: _ms(2026, 11, 29),
      );

      final List<ProjectDailyPoint> points = metrics.dailyPoints;
      expect(points.last.dayStartMs, _ms(2026, 11, 29, 0));
      expect(points.first.dayStartMs, _ms(2026, 11, 16, 0));
      for (int i = 1; i < points.length; i++) {
        final DateTime prev = points[i - 1].date;
        final DateTime curr = points[i].date;
        expect(
          DateTime(curr.year, curr.month, curr.day)
              .difference(DateTime(prev.year, prev.month, prev.day))
              .inDays,
          1,
          reason: '第 $i 个点与前一个点应恰好相差一天',
        );
      }
    });

    test('只有某一天有流水，其余天补零且顺序不乱', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: <TransactionModel>[
          _tx(
              amountCents: 32000,
              type: TransactionType.expense,
              when: _ms(2026, 11, 20, 9)),
        ],
        nowMs: _ms(2026, 11, 29),
      );

      final List<ProjectDailyPoint> points = metrics.dailyPoints;
      expect(points.length, 14);
      final int hitIndex =
          points.indexWhere((ProjectDailyPoint p) => !p.isEmpty);
      expect(hitIndex, 4, reason: '11/20 距 11/29 有 9 天，落在 14 天窗口的第 5 格');
      expect(points[hitIndex].expenseCents, 32000);
      expect(points[hitIndex].incomeCents, 0);
      expect(points.where((ProjectDailyPoint p) => p.isEmpty).length, 13);
    });
  });

  group('日维度统计口径', () {
    test('同一天多笔累加，收入与支出各走各的', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: <TransactionModel>[
          _tx(
              amountCents: 30000,
              type: TransactionType.expense,
              when: _ms(2026, 11, 29, 8)),
          _tx(
              amountCents: 12000,
              type: TransactionType.expense,
              when: _ms(2026, 11, 29, 15)),
          _tx(
              amountCents: 86000,
              type: TransactionType.income,
              when: _ms(2026, 11, 29, 20)),
        ],
        nowMs: _ms(2026, 11, 29, 22),
      );

      expect(metrics.todayExpenseCents, 42000);
      expect(metrics.todayIncomeCents, 86000);
      expect(metrics.todayNetCents, 44000);
      expect(metrics.today!.netCents, 44000);
      expect(metrics.activeDayCount, 1, reason: '只有今天有流水');
    });

    test('转账既不算投入也不算收入', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: <TransactionModel>[
          _tx(
            amountCents: 50000,
            type: TransactionType.transfer,
            when: _ms(2026, 11, 29, 10),
            targetAccountId: 'a2',
          ),
          _tx(
              amountCents: 20000,
              type: TransactionType.expense,
              when: _ms(2026, 11, 29, 11)),
        ],
        nowMs: _ms(2026, 11, 29, 22),
      );

      expect(metrics.todayExpenseCents, 20000, reason: '转账那 500 不该混进投入');
      expect(metrics.todayIncomeCents, 0);
      expect(metrics.expenseCents, 20000, reason: '累计口径同样跳过转账');
    });

    test('窗口之外的流水不进日维度，但仍进累计口径', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: <TransactionModel>[
          _tx(
              amountCents: 99000,
              type: TransactionType.expense,
              when: _ms(2026, 10, 1, 9)),
          _tx(
              amountCents: 10000,
              type: TransactionType.expense,
              when: _ms(2026, 11, 28, 9)),
        ],
        nowMs: _ms(2026, 11, 29),
      );

      expect(metrics.expenseCents, 109000, reason: '累计口径不看窗口');
      expect(metrics.todayExpenseCents, 0, reason: '今天没花钱');
      expect(
        metrics.dailyPoints.fold<int>(
          0,
          (int sum, ProjectDailyPoint p) => sum + p.expenseCents,
        ),
        10000,
        reason: '窗口内只有 11/28 那一笔',
      );
    });
  });

  group('跨月跨年边界', () {
    test('窗口可以跨月，日期不重不漏', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: const <TransactionModel>[],
        nowMs: _ms(2026, 12, 3),
      );

      final List<ProjectDailyPoint> points = metrics.dailyPoints;
      expect(points.first.date.month, 11);
      expect(points.first.date.day, 20);
      expect(points.last.date.month, 12);
      expect(points.last.date.day, 3);
      expect(points.length, 14);
    });

    test('窗口跨年时年份跟着走', () {
      final ProjectMetrics metrics = const ProjectCalculator().calculate(
        project: _project(),
        transactions: const <TransactionModel>[],
        nowMs: _ms(2027, 1, 3),
      );

      final List<ProjectDailyPoint> points = metrics.dailyPoints;
      expect(points.first.date.year, 2026);
      expect(points.first.date.month, 12);
      expect(points.first.date.day, 21);
      expect(points.last.date.year, 2027);
      expect(points.last.date.day, 3);
    });
  });

  group('回本三口径', () {
    test('只有 fixed 口径显示进度条', () {
      expect(
          const ProjectCalculator()
              .calculate(
                project: _project(basis: BreakEvenBasis.fixed),
                transactions: const <TransactionModel>[],
                nowMs: _ms(2026, 11, 29),
              )
              .showsProgress,
          isTrue);
      expect(
          const ProjectCalculator()
              .calculate(
                project: _project(basis: BreakEvenBasis.cumulative),
                transactions: const <TransactionModel>[],
                nowMs: _ms(2026, 11, 29),
              )
              .showsProgress,
          isFalse);
      expect(
          const ProjectCalculator()
              .calculate(
                project: _project(basis: BreakEvenBasis.mixed),
                transactions: const <TransactionModel>[],
                nowMs: _ms(2026, 11, 29),
              )
              .showsProgress,
          isFalse);
    });

    test('三口径下 isBreakEven 的判定不受影响', () {
      final List<TransactionModel> rows = <TransactionModel>[
        _tx(
            amountCents: 60000,
            type: TransactionType.income,
            when: _ms(2026, 11, 10, 9)),
      ];
      for (final BreakEvenBasis basis in BreakEvenBasis.values) {
        final ProjectMetrics metrics = const ProjectCalculator().calculate(
          project: _project(basis: basis),
          transactions: rows,
          nowMs: _ms(2026, 11, 29),
        );
        expect(metrics.isBreakEven, isTrue,
            reason: '口径 $basis 下净收益 600 > 回本线 500');
      }
    });
  });

  group('ProjectDailyPoint 值对象', () {
    test('netCents 与 isEmpty 只认自己的两个字段', () {
      const ProjectDailyPoint point = ProjectDailyPoint(
        dayStartMs: 0,
        incomeCents: 300,
        expenseCents: 500,
      );
      expect(point.netCents, -200);
      expect(point.isEmpty, isFalse);
      expect(
        const ProjectDailyPoint(dayStartMs: 0, incomeCents: 0, expenseCents: 0)
            .isEmpty,
        isTrue,
      );
    });
  });
}
