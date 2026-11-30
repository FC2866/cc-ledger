import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/domain/log_grouper.dart';

/// 日志按天分组的单元测试。
///
/// 分组是纯函数，唯一容易错的地方是「自然日」的定义：
/// 必须是本地时区的 00:00，而不是 UTC —— 用 UTC 分桶的话，
/// 东八区凌晨 0 点到 8 点的日志会被分到前一天。
void main() {
  OperationLogModel log(String id, DateTime at) {
    return OperationLogModel(
      id: id,
      action: OperationAction.create,
      targetType: OperationTarget.transaction,
      summary: '记了一笔支出 ￥35.00',
      createdAt: at.millisecondsSinceEpoch,
    );
  }

  group('groupLogsByDay', () {
    test('空输入给空列表', () {
      expect(groupLogsByDay(const <OperationLogModel>[]), isEmpty);
    });

    test('同一天的几条归一组，跨天分成两组', () {
      final DateTime base = DateTime(2026, 11, 29, 10);
      final List<LogDayGroup> groups = groupLogsByDay(<OperationLogModel>[
        log('a', base),
        log('b', base.add(const Duration(hours: 3))),
        log('c', base.subtract(const Duration(days: 1))),
      ]);
      expect(groups, hasLength(2));
      expect(groups.first.logs, hasLength(2));
      expect(groups.first.count, 2);
      expect(groups[1].logs, hasLength(1));
    });

    test('保持输入顺序，不重排', () {
      final DateTime d1 = DateTime(2026, 11, 29, 10);
      final DateTime d2 = DateTime(2026, 11, 28, 10);
      final List<LogDayGroup> groups = groupLogsByDay(<OperationLogModel>[
        log('a', d1),
        log('b', d2),
      ]);
      expect(groups.first.dayStartMs,
          DateTime(2026, 11, 29).millisecondsSinceEpoch);
      expect(
          groups[1].dayStartMs, DateTime(2026, 11, 28).millisecondsSinceEpoch);
    });

    test('凌晨 0 点后的日志算当天，不算前一天', () {
      final DateTime midnight = DateTime(2026, 11, 29, 0, 5);
      final List<LogDayGroup> groups =
          groupLogsByDay(<OperationLogModel>[log('a', midnight)]);
      expect(groups.single.dayStartMs,
          DateTime(2026, 11, 29).millisecondsSinceEpoch);
    });

    test('日期头：今天 / 昨天 / M 月 D 日', () {
      final DateTime now = DateTime.now();
      final DateTime today = DateTime(now.year, now.month, now.day, 10);
      final DateTime yesterday = today.subtract(const Duration(days: 1));
      final DateTime older = today.subtract(const Duration(days: 5));

      expect(
        groupLogsByDay(<OperationLogModel>[log('a', today)]).single.label,
        '今天',
      );
      expect(
        groupLogsByDay(<OperationLogModel>[log('b', yesterday)]).single.label,
        '昨天',
      );
      expect(
        groupLogsByDay(<OperationLogModel>[log('c', older)]).single.label,
        '${older.month} 月 ${older.day} 日',
      );
    });
  });

  group('formatLogClock', () {
    test('两位补零', () {
      expect(
          formatLogClock(DateTime(2026, 11, 29, 9, 5).millisecondsSinceEpoch),
          '09:05');
      expect(
          formatLogClock(DateTime(2026, 11, 29, 23, 59).millisecondsSinceEpoch),
          '23:59');
      expect(
          formatLogClock(DateTime(2026, 11, 29, 0, 0).millisecondsSinceEpoch),
          '00:00');
    });
  });
}
