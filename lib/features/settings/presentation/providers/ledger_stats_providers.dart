import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';

/// 本地数据家底的一次快照（V7 二）。
///
/// 【为什么单独一个模型而不是九个 int 参数】家底页要同时展示九个数，
/// 九个参数传下去以后每加一项都要改三处签名；而且「这一批数是同一次
/// 查询得到的」这件事，只有装进同一个对象才表达得出来 —— 分开查会出现
/// 交易数是新的、标签数是旧的这种半截状态。
@immutable
class LedgerStats {
  const LedgerStats({
    required this.transactions,
    required this.accounts,
    required this.activeAccounts,
    required this.categories,
    required this.projects,
    required this.activeProjects,
    required this.tags,
    required this.templates,
    required this.recurringPlans,
    required this.pendingDrafts,
    required this.snapshots,
    required this.logs,
  });

  /// 全部流水笔数（不分视角：家底报的是库里有多少条）。
  final int transactions;

  /// 账户总数与其中仍在用的数量。
  final int accounts;
  final int activeAccounts;

  /// 分类总数（含归档）。
  final int categories;

  /// 项目总数与进行中的数量。
  final int projects;
  final int activeProjects;

  /// 不同标签的个数（不是「打了标签的流水笔数」）。
  final int tags;

  final int templates;
  final int recurringPlans;

  /// 还没确认的周期草稿：这个数大于 0 时首页会顶一条横幅。
  final int pendingDrafts;

  final int snapshots;

  /// 操作日志条数（V22 L13）。
  ///
  /// 【为什么家底页要报这一项】日志页自己只说「最近发生了什么」，
  /// 从不说「我攒了多少条」。而它是唯一会被 [OperationLogDao.prune]
  /// 悄悄裁掉的表 —— 用户看不到这个数，就永远不知道「2000 条封顶」
  /// 意味着多久以前的记录已经没了。
  final int logs;

  /// 十项全 0。加载中与「空账本」共用这一个值：
  /// 空账本本来就该显示 0，不必另画一套骨架。
  static const LedgerStats empty = LedgerStats(
    transactions: 0,
    accounts: 0,
    activeAccounts: 0,
    categories: 0,
    projects: 0,
    activeProjects: 0,
    tags: 0,
    templates: 0,
    recurringPlans: 0,
    pendingDrafts: 0,
    snapshots: 0,
    logs: 0,
  );
}

/// 家底统计。
///
/// watch [ledgerRevisionProvider]：任何一次写账都会 bump 版本号，
/// 回到这一页时数字自动跟着变，不需要手动刷新按钮。
///
/// 九项查询走 Future.wait 并发：串行的话这一页的加载时间等于九次
/// 往返之和，而它们之间没有任何依赖关系。
final FutureProvider<LedgerStats> ledgerStatsProvider =
    FutureProvider<LedgerStats>((Ref ref) async {
  ref.watch(ledgerRevisionProvider);

  final transactionDao = ref.watch(transactionDaoProvider);
  final accountDao = ref.watch(accountDaoProvider);
  final categoryDao = ref.watch(categoryDaoProvider);
  final projectDao = ref.watch(projectDaoProvider);
  final templateDao = ref.watch(templateDaoProvider);
  final planDao = ref.watch(recurringPlanDaoProvider);
  final draftDao = ref.watch(recurringDraftDaoProvider);
  final snapshotDao = ref.watch(snapshotDaoProvider);
  final operationLogDao = ref.watch(operationLogDaoProvider);

  final List<Object> results = await Future.wait<Object>(<Future<Object>>[
    transactionDao.count(),
    accountDao.count(),
    accountDao.getActive(),
    categoryDao.count(),
    projectDao.count(),
    projectDao.getActive(),
    transactionDao.queryTagCounts(),
    templateDao.count(),
    planDao.count(),
    draftDao.countPending(),
    snapshotDao.count(),
    operationLogDao.count(),
  ]);

  return LedgerStats(
    transactions: results[0] as int,
    accounts: results[1] as int,
    activeAccounts: (results[2] as List<Object?>).length,
    categories: results[3] as int,
    projects: results[4] as int,
    activeProjects: (results[5] as List<Object?>).length,
    tags: (results[6] as Map<String, int>).length,
    templates: results[7] as int,
    recurringPlans: results[8] as int,
    pendingDrafts: results[9] as int,
    snapshots: results[10] as int,
    logs: results[11] as int,
  );
});
