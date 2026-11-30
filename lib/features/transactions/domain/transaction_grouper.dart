import '../data/models/transaction_model.dart';

/// 一天的流水聚合。日期分组列表的最小单元。
///
/// [dayStartMs] 是该日 00:00:00.000 的毫秒时间戳，用作分组的稳定身份
/// （不能用 DateTime 当 key：它带时区，跨 DST 比较会错位）。
class TransactionDayGroup {
  const TransactionDayGroup({
    required this.dayStartMs,
    required this.transactions,
  });

  /// 当天 00:00 的本地时间毫秒戳。
  final int dayStartMs;

  /// 当天流水，按 date 倒序（与 DAO 的 orderBy 一致）。
  final List<TransactionModel> transactions;

  /// 当天笔数。
  int get count => transactions.length;

  /// 当天记入汇总的净额（分）：收入为正、支出为负、转账为 0。
  int get netCents => transactions.fold<int>(
        0,
        (int sum, TransactionModel tx) => sum + tx.signedAmountCents,
      );

  /// 当天收入合计（分，不含转账）。
  int get incomeCents => transactions
      .where((TransactionModel tx) => tx.type == TransactionType.income)
      .fold<int>(0, (int sum, TransactionModel tx) => sum + tx.amountCents);

  /// 当天支出合计（分，不含转账）。
  int get expenseCents => transactions
      .where((TransactionModel tx) => tx.type == TransactionType.expense)
      .fold<int>(0, (int sum, TransactionModel tx) => sum + tx.amountCents);

  /// 是否只有转账（此时不显示净额，避免「当天 ±0」的误导）。
  bool get transferOnly =>
      transactions.every((TransactionModel tx) => tx.isTransfer);
}

/// 把扁平流水按「本地自然日」分组。
///
/// 纯函数：不读时钟、不碰数据库、不依赖 Flutter。输入顺序即输出顺序
/// （DAO 已经按 `date DESC, created_at DESC` 排好，这里只做归并，
/// 不重排 —— 同一天内保留 created_at 的先后，用户看到的是记账顺序）。
///
/// 分组键取本地日 00:00：用户眼里的「今天」是本地自然日，
/// 不是 UTC 日，也不是 24 小时滚动窗口。
List<TransactionDayGroup> groupTransactionsByDay(
  List<TransactionModel> transactions,
) {
  if (transactions.isEmpty) return const <TransactionDayGroup>[];

  final Map<int, List<TransactionModel>> buckets =
      <int, List<TransactionModel>>{};
  final List<int> order = <int>[];

  for (final TransactionModel tx in transactions) {
    final int dayStart = dayStartOf(tx.date);
    final List<TransactionModel>? bucket = buckets[dayStart];
    if (bucket == null) {
      buckets[dayStart] = <TransactionModel>[tx];
      order.add(dayStart);
    } else {
      bucket.add(tx);
    }
  }

  return <TransactionDayGroup>[
    for (final int dayStart in order)
      TransactionDayGroup(
        dayStartMs: dayStart,
        transactions: List<TransactionModel>.unmodifiable(buckets[dayStart]!),
      ),
  ];
}

/// 毫秒时间戳 -> 当天 00:00:00.000 的毫秒时间戳（本地时区）。
int dayStartOf(int ms) {
  final DateTime dt = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(dt.year, dt.month, dt.day).millisecondsSinceEpoch;
}

/// 分组标题文案。
///
/// 只有「今天 / 昨天」用相对词，其余用 M月d日 + 星期 ——
/// 记账时回溯几天很常见，写绝对日期比写「3 天前」好定位。
String dayGroupLabel(int dayStartMs, {DateTime? now}) {
  final DateTime day = DateTime.fromMillisecondsSinceEpoch(dayStartMs);
  final DateTime today = _dateOnly(now ?? DateTime.now());
  final int diffDays = today.difference(day).inDays;

  if (diffDays == 0) return '今天';
  if (diffDays == 1) return '昨天';

  const List<String> weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
  final String md = '${day.month}月${day.day}日';
  final String weekday = '周${weekdays[day.weekday - 1]}';
  return '$md $weekday';
}

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);
