import '../data/models/operation_log_model.dart';

/// 一天的日志聚合。
///
/// [dayStartMs] 是该日 00:00:00.000 的本地毫秒戳，用作分组身份 ——
/// 不用 DateTime 当 key：它带时区，跨 DST 比较会错位。
class LogDayGroup {
  const LogDayGroup({required this.dayStartMs, required this.logs});

  /// 当天 00:00 的本地时间毫秒戳。
  final int dayStartMs;

  /// 当天日志，按 created_at 倒序。
  final List<OperationLogModel> logs;

  int get count => logs.length;

  /// 日期头文案：今天 / 昨天 / M 月 D 日（跨年补年份）。
  String get label {
    final DateTime day = DateTime.fromMillisecondsSinceEpoch(dayStartMs);
    final DateTime now = DateTime.now();
    final int todayStart = _dayStartOfMs(now.millisecondsSinceEpoch);
    final int diff = (todayStart - dayStartMs) ~/ Duration.millisecondsPerDay;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (day.year == now.year) return '${day.month} 月 ${day.day} 日';
    return '${day.year} 年 ${day.month} 月 ${day.day} 日';
  }
}

/// 把日志按「本地自然日」分组。
///
/// 纯函数：不读数据库、不依赖 Flutter。输入顺序即输出顺序 ——
/// DAO 已按 `created_at DESC` 排好，这里只归并不重排。
List<LogDayGroup> groupLogsByDay(List<OperationLogModel> logs) {
  if (logs.isEmpty) return const <LogDayGroup>[];

  final Map<int, List<OperationLogModel>> buckets =
      <int, List<OperationLogModel>>{};
  final List<int> order = <int>[];

  for (final OperationLogModel log in logs) {
    final int dayStart = _dayStartOfMs(log.createdAt);
    final List<OperationLogModel>? bucket = buckets[dayStart];
    if (bucket == null) {
      buckets[dayStart] = <OperationLogModel>[log];
      order.add(dayStart);
    } else {
      bucket.add(log);
    }
  }

  return <LogDayGroup>[
    for (final int dayStart in order)
      LogDayGroup(dayStartMs: dayStart, logs: buckets[dayStart]!),
  ];
}

/// 时间戳落到本地自然日的 00:00。
int _dayStartOfMs(int ms) {
  final DateTime local = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(local.year, local.month, local.day).millisecondsSinceEpoch;
}

/// 行内时间文案：HH:mm，两位补零。
String formatLogClock(int ms) {
  final DateTime local = DateTime.fromMillisecondsSinceEpoch(ms);
  final String h = local.hour.toString().padLeft(2, '0');
  final String m = local.minute.toString().padLeft(2, '0');
  return '$h:$m';
}
