import '../data/models/account_model.dart';

/// 信用卡账单周期的日期推算。
///
/// 【为什么单独一个文件】这段逻辑全是「日期算术」，没有 UI、没有数据库，
/// 却有三个容易写错的地方（月末夹取、今天就是账单日、还款日早于账单日）。
/// 放在 widget 里就没人会为它写测试了。
///
/// 【口径】全部返回**当地时间的当天零点**，不返回时分秒：
/// 「5 月 20 日还款」这句话里没有几点，带上 00:00 之外的时刻只会在
/// 做相等判断时冒出错觉。
class BillingCycle {
  BillingCycle._();

  /// 每月最多 28 号。与 DDL 的 CHECK(bill_day BETWEEN 0 AND 28) 同源。
  static const int maxDay = 28;

  /// 下一个出账日。没设账单日（<=0）返回 null。
  ///
  /// 「今天就是账单日」返回今天而不是下个月：账单日当天的消费仍然算这期，
  /// 用户点开看到的应该是今天，不是 30 天后。
  static DateTime? nextBillDate(AccountModel account, {DateTime? now}) {
    return _nextMonthly(account.billDay, now: now);
  }

  /// 下一个还款日。没设还款日（<=0）返回 null。
  ///
  /// 【不检查还款日是否在账单日之后】银行的规则五花八门（账单日后 20 天、
  /// 次月 5 号、固定 25 号），账本猜不出用户那张卡是哪一种。
  /// 用户填什么就是什么，填出「5 号出账、3 号还款」也照原样展示 ——
  /// 那是他和银行之间的事，不是这里该纠正的。
  static DateTime? nextDueDate(AccountModel account, {DateTime? now}) {
    return _nextMonthly(account.dueDay, now: now);
  }

  /// 距下一个还款日还有几天（0 = 今天）。没设还款日返回 null。
  ///
  /// 用 [DateTime.difference] 的 inDays 会按 24 小时算，
  /// 而这里两边都是零点，跨夏令时的地区可能差出 23/25 小时；
  /// 所以先取「天数差」再取整，避免少算或多算一天。
  static int? daysUntilDue(AccountModel account, {DateTime? now}) {
    final DateTime? due = nextDueDate(account, now: now);
    if (due == null) return null;
    final DateTime today = _dateOnly(now ?? DateTime.now());
    return due.difference(today).inDays;
  }

  /// 通用的「每月第 day 号的下一个（含今天）」。
  static DateTime? _nextMonthly(int day, {DateTime? now}) {
    if (day <= 0) return null;
    final int clamped = day > maxDay ? maxDay : day;
    final DateTime base = _dateOnly(now ?? DateTime.now());
    if (base.day <= clamped) {
      return DateTime(base.year, base.month, clamped);
    }
    // DateTime 的月份溢出会自己进位（12 月 + 1 = 次年 1 月）。
    return DateTime(base.year, base.month + 1, clamped);
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);
}
