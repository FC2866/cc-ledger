import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/features/budget/domain/budget_pace.dart';

/// 预算节奏（V12 批 2）。
///
/// 两个纯函数，不读时钟 —— 时钟由调用方传进来。这样「还剩几天」
/// 可以用固定日期穷举，不必等真实的月底。
void main() {
  group('剩余天数', () {
    test('当月：含今天', () {
      // 11 月 30 天，今天是 25 号，还剩 25..30 共 6 天。
      expect(
        remainingDaysInMonth(
          month: DateTime(2026, 11),
          now: DateTime(2026, 11, 25, 9, 30),
        ),
        6,
      );
    });

    test('当月最后一天还剩 1 天，不是 0', () {
      // 写成 0 会让「日均」变成除零，而那天的钱明明还能花。
      expect(
        remainingDaysInMonth(
          month: DateTime(2026, 11),
          now: DateTime(2026, 11, 30, 23, 59),
        ),
        1,
      );
    });

    test('已过去的月份返回 0', () {
      expect(
        remainingDaysInMonth(
          month: DateTime(2026, 9),
          now: DateTime(2026, 11, 25),
        ),
        0,
      );
    });

    test('未来的月份返回整月天数', () {
      expect(
        remainingDaysInMonth(
          month: DateTime(2027, 2),
          now: DateTime(2026, 11, 25),
        ),
        28,
      );
    });

    test('闰年 2 月是 29 天', () {
      expect(
        remainingDaysInMonth(
          month: DateTime(2028, 2),
          now: DateTime(2028, 2, 1),
        ),
        29,
      );
    });
  });

  group('日均', () {
    test('剩余额度摊到剩余天数，向下取整', () {
      // 100000 / 7 = 14285.7 -> 14285。多算一分钱月底就会超。
      expect(
        dailyAllowanceCents(remainingCents: 100000, daysLeft: 7),
        14285,
      );
    });

    test('已经超支不给日均', () {
      expect(
        dailyAllowanceCents(remainingCents: -1200, daysLeft: 5),
        isNull,
      );
    });

    test('剩余为 0 不给日均', () {
      expect(
        dailyAllowanceCents(remainingCents: 0, daysLeft: 5),
        isNull,
      );
    });

    test('本月已过完不给日均', () {
      expect(
        dailyAllowanceCents(remainingCents: 5000, daysLeft: 0),
        isNull,
      );
    });

    test('剩余不足一天的量，日均是 0 而不是 null', () {
      // 0 的意思是「一天能花 0 分」，是个真答案；null 是「这个问题不成立」。
      expect(
        dailyAllowanceCents(remainingCents: 3, daysLeft: 7),
        0,
      );
    });
  });
}
