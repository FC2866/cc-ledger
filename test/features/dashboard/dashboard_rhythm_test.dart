import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/dashboard/domain/dashboard_rhythm.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 首页节奏三卡背后的纯函数。
///
/// 这三条规则最容易在「看起来对」的地方出错，所以逐条钉死：
/// 一天的分组必须按**本地零点**（不是 UTC，也不是原始毫秒），
/// 连续天数在今天没记时必须从昨天起算（否则每天零点归零一次），
/// 月分桶必须返回满月长度（缺的日子补空格，不然日历会错位）。
void main() {
  group('dayStartMs', () {
    test('把同一天的任意时刻归到同一个本地零点', () {
      final int morning = DateTime(2026, 3, 8, 0, 30).millisecondsSinceEpoch;
      final int noon = DateTime(2026, 3, 8, 12, 30).millisecondsSinceEpoch;
      final int night = DateTime(2026, 3, 8, 23, 59).millisecondsSinceEpoch;
      expect(dayStartMs(morning), dayStartMs(noon));
      expect(dayStartMs(noon), dayStartMs(night));
      expect(dayStartMs(noon), DateTime(2026, 3, 8).millisecondsSinceEpoch);
    });

    test('不同天不会被合并', () {
      final int a = DateTime(2026, 3, 8, 23, 59).millisecondsSinceEpoch;
      final int b = DateTime(2026, 3, 9, 0, 1).millisecondsSinceEpoch;
      expect(dayStartMs(a), isNot(dayStartMs(b)));
    });
  });

  group('streakDays', () {
    DateTime day(int offset) {
      final DateTime today = DateTime(2026, 3, 10);
      return DateTime(today.year, today.month, today.day - offset);
    }

    Set<int> setOf(List<int> offsets) =>
        offsets.map((int o) => day(o).millisecondsSinceEpoch).toSet();

    test('今天记了就含今天', () {
      expect(streakDays(setOf(<int>[0, 1, 2]), today: day(0)), 3);
    });

    test('今天还没记时从昨天起算，不归零', () {
      // 这是最容易写错的一条：如果只从今天往前数，用户每天早上打开
      // 都会看到「0 天」，连续天数等于每天重置一次。
      expect(streakDays(setOf(<int>[1, 2, 3]), today: day(0)), 3);
    });

    test('昨天也断了就从零开始', () {
      expect(streakDays(setOf(<int>[2, 3, 4]), today: day(0)), 0);
    });

    test('中间缺一天，只数到断点', () {
      expect(streakDays(setOf(<int>[0, 1, 3, 4]), today: day(0)), 2);
    });

    test('空集合是 0', () {
      expect(streakDays(<int>{}, today: day(0)), 0);
    });
  });

  group('bucketMonthByDay', () {
    TransactionModel row({
      required DateTime at,
      required int cents,
      TransactionType type = TransactionType.expense,
    }) {
      return TransactionModel.createFromCents(
        amountCents: cents,
        type: type,
        accountId: 'acc',
        date: at.millisecondsSinceEpoch,
      );
    }

    test('返回满月长度，缺的日子补空桶', () {
      final List<DayBucket> buckets = bucketMonthByDay(
        <TransactionModel>[row(at: DateTime(2026, 2, 3, 9), cents: 1200)],
        month: DateTime(2026, 2),
      );
      // 2026 年 2 月是 28 天。
      expect(buckets.length, 28);
      expect(buckets.first.day, 1);
      expect(buckets.last.day, 28);
      expect(buckets[2].isEmpty, isFalse);
      expect(buckets[2].expenseCents, 1200);
      expect(buckets[1].isEmpty, isTrue);
    });

    test('窗口外的行被丢弃', () {
      final List<DayBucket> buckets = bucketMonthByDay(
        <TransactionModel>[
          row(at: DateTime(2026, 1, 31, 23), cents: 500),
          row(at: DateTime(2026, 3, 1, 1), cents: 700),
        ],
        month: DateTime(2026, 2),
      );
      expect(buckets.every((DayBucket b) => b.isEmpty), isTrue);
    });

    test('同一天多笔累加，收入与支出分开计', () {
      final List<DayBucket> buckets = bucketMonthByDay(
        <TransactionModel>[
          row(at: DateTime(2026, 2, 5, 9), cents: 1000),
          row(at: DateTime(2026, 2, 5, 19), cents: 2500),
          row(
            at: DateTime(2026, 2, 5, 20),
            cents: 8000,
            type: TransactionType.income,
          ),
        ],
        month: DateTime(2026, 2),
      );
      final DayBucket day5 = buckets[4];
      expect(day5.count, 3);
      expect(day5.expenseCents, 3500);
      expect(day5.incomeCents, 8000);
    });
  });

  group('DashboardStreak', () {
    test('empty 是 0 天且没有下一里程碑', () {
      expect(DashboardStreak.empty.days, 0);
      expect(DashboardStreak.empty.nextMilestone, kStreakMilestones.first);
    });

    test('越过里程碑后指向下一个', () {
      const DashboardStreak streak = DashboardStreak(
        days: 8,
        daysWithEntries: <int>{},
        todayMs: 0,
      );
      expect(streak.nextMilestone, 14);
      expect(streak.toNextMilestone, 6);
    });

    test('全部达成后 nextMilestone 为 null', () {
      const DashboardStreak streak = DashboardStreak(
        days: 60,
        daysWithEntries: <int>{},
        todayMs: 0,
      );
      expect(streak.nextMilestone, isNull);
    });
  });
}
