import '../data/models/operation_log_model.dart';

/// 日志页的时间窗口（V22 L10）。
///
/// 【为什么是四档而不是日期选择器】翻日志的问题是「上周到底动了什么」，「6 月 3 日
/// 那天」这种精确到天的需求，日志涨到几千条之前不存在。四档一按就换，
/// 比弹个日历快得多。
enum LogTimeRange {
  all('all', '全部'),
  // 标签写「今日」而不是「今天」：日志按天分组时自带一个「今天」的日期头，
  // 筛选条再写一个「今天」，屏幕上同时出现两个一模一样的词，用户分不清
  // 哪个是筛选、哪个是分组标题。
  today('today', '今日'),
  week('week', '近 7 天'),
  month('month', '近 30 天');

  const LogTimeRange(this.value, this.label);

  final String value;
  final String label;

  static LogTimeRange fromValue(String? raw) {
    return LogTimeRange.values.firstWhere(
      (LogTimeRange r) => r.value == raw,
      orElse: () => LogTimeRange.all,
    );
  }

  /// 该窗口的起点（本地自然日 00:00 的毫秒戳），[all] 返回 null（不筛）。
  ///
  /// 【为什么按自然日算而不是 now - 7*24h】用户说「近 7 天」指的是
  /// 「从上周三到现在」这一整段，不是「168 小时前那一刻」。差几个小时，
  /// 早上八点翻日志就会少看见一条昨天晚上十一点的记录。
  int? sinceMs(DateTime now) {
    switch (this) {
      case LogTimeRange.all:
        return null;
      case LogTimeRange.today:
        return DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
      case LogTimeRange.week:
        return DateTime(now.year, now.month, now.day - 6)
            .millisecondsSinceEpoch;
      case LogTimeRange.month:
        return DateTime(now.year, now.month, now.day - 29)
            .millisecondsSinceEpoch;
    }
  }
}

/// 日志页的筛选条件（V22 L10）。
///
/// 【为什么三个维度可以同时生效】「最近的删除」是最常见的组合：先点删除，
/// 再点近 7 天。分开做会变成两套互斥的筛选，用户得来回切。
class LogFilter {
  const LogFilter({
    this.action,
    this.targetType,
    this.range = LogTimeRange.all,
  });

  final OperationAction? action;
  final OperationTarget? targetType;
  final LogTimeRange range;

  /// 一个条件都没设 —— 这时列表就是「最近 N 条」的原样。
  bool get isEmpty =>
      action == null && targetType == null && range == LogTimeRange.all;

  /// 有没有真的动过点什么（给「清除筛选」按钮判断显不显示）。
  bool get isActive => !isEmpty;

  /// 生效的条件个数，用于筛选条上的计数徽标。
  int get activeCount {
    int n = 0;
    if (action != null) n++;
    if (targetType != null) n++;
    if (range != LogTimeRange.all) n++;
    return n;
  }

  /// 三档都是「可空 + 可选」，copyWith 需要一个能把字段清回 null 的口子，
  /// 所以用哨兵而不是普通可空参数：传 [keep] 表示不改，传 null 表示清空。
  LogFilter copyWith({
    Object? action = keep,
    Object? targetType = keep,
    LogTimeRange? range,
  }) {
    return LogFilter(
      action:
          identical(action, keep) ? this.action : action as OperationAction?,
      targetType: identical(targetType, keep)
          ? this.targetType
          : targetType as OperationTarget?,
      range: range ?? this.range,
    );
  }

  /// copyWith 的「这个字段别动」哨兵。
  static const Object keep = Object();

  @override
  bool operator ==(Object other) {
    return other is LogFilter &&
        other.action == action &&
        other.targetType == targetType &&
        other.range == range;
  }

  @override
  int get hashCode => Object.hash(action, targetType, range);
}
