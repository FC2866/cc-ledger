import 'package:flutter/foundation.dart';

import '../../transactions/data/models/account_model.dart';
import '../../transactions/data/models/transaction_model.dart';

/// 一个时间窗口内的收支汇总。
///
/// 刻意不含「余额」：余额是账户的属性，与视角无关；把两者塞进同一个
/// 值对象，会让「切到项目视角后资产结余变了」这种 bug 看起来像设计。
@immutable
class DashboardSummary {
  const DashboardSummary({
    required this.incomeCents,
    required this.expenseCents,
    required this.count,
  });

  static const DashboardSummary empty = DashboardSummary(
    incomeCents: 0,
    expenseCents: 0,
    count: 0,
  );

  /// 收入合计（分，恒为正）。
  final int incomeCents;

  /// 支出合计（分，恒为正）。
  final int expenseCents;

  /// 计入汇总的流水笔数（转账不计）。
  final int count;

  /// 净结余 = 收入 - 支出。可为负。
  int get netCents => incomeCents - expenseCents;

  bool get isEmpty => count == 0;
}

/// 汇总某个月的收支。
///
/// 转账被排除：它只是钱在账户之间挪位置，既不产生收入也不产生支出，
/// 计入任何一边都会让月度数字虚高。
///
/// [month] 只取 year / month 两个字段；区间是左闭右开
/// [月初, 次月初)，跨年由 DateTime 自身归一化（13 月 → 次年 1 月）。
DashboardSummary summarizeMonth(
  List<TransactionModel> transactions, {
  required DateTime month,
}) {
  final int startMs = DateTime(month.year, month.month).millisecondsSinceEpoch;
  final int endMs =
      DateTime(month.year, month.month + 1).millisecondsSinceEpoch;

  int income = 0;
  int expense = 0;
  int count = 0;

  for (final TransactionModel transaction in transactions) {
    if (transaction.date < startMs || transaction.date >= endMs) {
      continue;
    }
    switch (transaction.type) {
      case TransactionType.income:
        income += transaction.amountCents;
        count += 1;
      case TransactionType.expense:
        expense += transaction.amountCents;
        count += 1;
      case TransactionType.transfer:
        // 不计入汇总，也不计入笔数。
        break;
    }
  }

  return DashboardSummary(
    incomeCents: income,
    expenseCents: expense,
    count: count,
  );
}

/// 资产结余 = 全部账户余额之和。
///
/// 不按视角过滤：项目里的钱也是用户的钱，把它从「资产」里扣掉会让人以为
/// 亏了。项目口径的盈亏由 ProjectCalculator 单独回答。
int totalBalanceCents(Iterable<AccountModel> accounts) {
  int total = 0;
  for (final AccountModel account in accounts) {
    total += account.balanceCents;
  }
  return total;
}
