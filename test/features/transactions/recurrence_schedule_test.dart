import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';

int _ms(int year, int month, int day) =>
    DateTime(year, month, day).millisecondsSinceEpoch;

DateTime _dt(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

/// 周期账单的日期推算（指令 22 二①）。
///
/// 这块纯 Dart、不读时钟，所以月末 / 闰年 / 跨年这些边界可以穷举。
/// 全部分支的错误后果都一样：用户的房租在 2 月消失，或者 3 月扣两次。
void main() {
  group('月份长度与钳位', () {
    test('闰年 2 月 29 天，平年 28 天', () {
      expect(RecurrenceSchedule.daysInMonth(2024, 2), 29);
      expect(RecurrenceSchedule.daysInMonth(2026, 2), 28);
      expect(RecurrenceSchedule.daysInMonth(2026, 4), 30);
      expect(RecurrenceSchedule.daysInMonth(2026, 12), 31);
    });

    test('「每月 31 日」在短月钳到月末，不会跳到下个月', () {
      expect(
        RecurrenceSchedule.clampToMonth(DateTime(2026, 2, 1), 31),
        DateTime(2026, 2, 28),
      );
      expect(
        RecurrenceSchedule.clampToMonth(DateTime(2024, 2, 1), 31),
        DateTime(2024, 2, 29),
      );
      expect(
        RecurrenceSchedule.clampToMonth(DateTime(2026, 4, 1), 31),
        DateTime(2026, 4, 30),
      );
      expect(
        RecurrenceSchedule.clampToMonth(DateTime(2026, 5, 1), 0),
        DateTime(2026, 5, 1),
        reason: '0 号兜底到 1 号，不能算出 4 月 30 日',
      );
    });

    test('startOfDayMs 把时间截到当天零点', () {
      final int noon =
          DateTime(2026, 11, 29, 12, 34, 56).millisecondsSinceEpoch;
      expect(RecurrenceSchedule.startOfDayMs(noon), _ms(2026, 11, 29));
    });
  });

  group('第一次到期日', () {
    test('当天正好是设定的星期几，就算今天到期', () {
      final DateTime from = DateTime(2026, 11, 29);
      final int due = RecurrenceSchedule.firstDueOnOrAfter(
        fromMs: from.millisecondsSinceEpoch,
        frequency: RecurrenceFrequency.weekly,
        dayOfWeek: from.weekday,
      );
      expect(due, _ms(2026, 11, 29), reason: '上午建好计划，下午就该能在首页看到它到期');
    });

    test('每周：往后推到下一个指定星期几', () {
      final DateTime from = DateTime(2026, 11, 29);
      final int target = from.weekday % 7 + 1;
      final int due = RecurrenceSchedule.firstDueOnOrAfter(
        fromMs: from.millisecondsSinceEpoch,
        frequency: RecurrenceFrequency.weekly,
        dayOfWeek: target,
      );
      expect(due, _ms(2026, 11, 30));
      expect(_dt(due).weekday, target);
    });

    test('每月：本月的那天已经过去，就顺延到下个月', () {
      expect(
        RecurrenceSchedule.firstDueOnOrAfter(
          fromMs: _ms(2026, 11, 29),
          frequency: RecurrenceFrequency.monthly,
          dayOfMonth: 15,
        ),
        _ms(2026, 12, 15),
      );
    });

    test('每月 31 日：本月只有 30 天，就落在 30 日', () {
      expect(
        RecurrenceSchedule.firstDueOnOrAfter(
          fromMs: _ms(2026, 11, 29),
          frequency: RecurrenceFrequency.monthly,
          dayOfMonth: 31,
        ),
        _ms(2026, 11, 30),
      );
    });

    test('没给星期几 / 号数时用当天兜底，不会算出过去的时间', () {
      final int due = RecurrenceSchedule.firstDueOnOrAfter(
        fromMs: _ms(2026, 11, 29),
        frequency: RecurrenceFrequency.monthly,
      );
      expect(due, _ms(2026, 11, 29));
    });
  });

  group('下一次到期日', () {
    test('每周严格 +7 天', () {
      expect(
        RecurrenceSchedule.nextAfter(
          dueMs: _ms(2026, 11, 29),
          frequency: RecurrenceFrequency.weekly,
        ),
        _ms(2026, 12, 6),
      );
    });

    test('每月从 1 月 31 日推到 2 月 28 日，再推回 3 月 31 日', () {
      final int feb = RecurrenceSchedule.nextAfter(
        dueMs: _ms(2027, 1, 31),
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 31,
      );
      expect(feb, _ms(2027, 2, 28), reason: '2027 不是闰年');

      final int mar = RecurrenceSchedule.nextAfter(
        dueMs: feb,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 31,
      );
      expect(mar, _ms(2027, 3, 31), reason: '不能因为 2 月被钳成 28 日就永久记住 28 日');
    });

    test('跨年：12 月 15 日的下一次是次年 1 月 15 日', () {
      expect(
        RecurrenceSchedule.nextAfter(
          dueMs: _ms(2026, 12, 15),
          frequency: RecurrenceFrequency.monthly,
          dayOfMonth: 15,
        ),
        _ms(2027, 1, 15),
      );
    });
  });

  group('到期判断与文案', () {
    test('当天到期算到期，明天不算', () {
      expect(
        RecurrenceSchedule.isDue(
            dueMs: _ms(2026, 11, 29), nowMs: _ms(2026, 11, 29)),
        isTrue,
      );
      expect(
        RecurrenceSchedule.isDue(
          dueMs: _ms(2026, 11, 30),
          nowMs: DateTime(2026, 11, 29, 23, 59).millisecondsSinceEpoch,
        ),
        isFalse,
      );
      expect(
        RecurrenceSchedule.isDue(
            dueMs: _ms(2026, 11, 20), nowMs: _ms(2026, 11, 29)),
        isTrue,
        reason: '逾期当然也算到期，否则提醒条永远不出现',
      );
    });

    test('逾期天数：当天 0，过去为正，未来为负', () {
      expect(
        RecurrenceSchedule.overdueDays(
            dueMs: _ms(2026, 11, 29), nowMs: _ms(2026, 11, 29)),
        0,
      );
      expect(
        RecurrenceSchedule.overdueDays(
            dueMs: _ms(2026, 11, 27), nowMs: _ms(2026, 11, 29)),
        2,
      );
      expect(
        RecurrenceSchedule.overdueDays(
            dueMs: _ms(2026, 12, 2), nowMs: _ms(2026, 11, 29)),
        -3,
      );
    });

    test('文案：今天 / 明天 / N 天后 / 逾期 N 天', () {
      final int now = _ms(2026, 11, 29);
      expect(RecurrenceSchedule.dueLabel(dueMs: _ms(2026, 11, 29), nowMs: now),
          '今天到期');
      expect(RecurrenceSchedule.dueLabel(dueMs: _ms(2026, 11, 30), nowMs: now),
          '明天到期');
      expect(RecurrenceSchedule.dueLabel(dueMs: _ms(2026, 12, 2), nowMs: now),
          '3 天后');
      expect(RecurrenceSchedule.dueLabel(dueMs: _ms(2026, 11, 27), nowMs: now),
          '逾期 2 天');
    });

    test('频率描述：每周三 / 每月 15 日', () {
      expect(
        RecurrenceSchedule.describe(
            frequency: RecurrenceFrequency.weekly, dayOfWeek: 3),
        '每周三',
      );
      expect(
        RecurrenceSchedule.describe(
            frequency: RecurrenceFrequency.monthly, dayOfMonth: 15),
        '每月 15 日',
      );
      expect(kWeekdayShortNames.length, 8, reason: '索引 1..7，第 0 位留空');
    });
  });
}
