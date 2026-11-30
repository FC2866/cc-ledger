import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/providers/account_providers.dart';
import '../../../transactions/presentation/providers/category_providers.dart';
import '../../domain/dashboard_rhythm.dart';
import '../../domain/dashboard_summary.dart';

/// 首页当前查看的月份（归一化到当月 1 日 00:00）。
///
/// 存 DateTime 而不是存 "2026-11" 字符串：字符串要么每次解析，要么在
/// 比较时踩本地时区的坑。归一化放在 setMonth 里做一次，下游全是纯比较。
class DashboardMonth extends Notifier<DateTime> {
  @override
  DateTime build() {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  void setMonth(DateTime month) {
    state = DateTime(month.year, month.month);
  }

  /// 相对当前查看月份前后翻页。
  void shift(int months) {
    state = DateTime(state.year, state.month + months);
  }

  void resetToToday() {
    final DateTime now = DateTime.now();
    state = DateTime(now.year, now.month);
  }
}

final dashboardMonthProvider =
    NotifierProvider<DashboardMonth, DateTime>(DashboardMonth.new);

/// 当前视角 + 当前月份的收支汇总。
///
/// 这里刻意只查一次库：DAO 已经支持 scope + 时间区间，
/// 在 SQL 层过滤比取全表回来再 where 更省，也不会随流水增长变慢。
final dashboardSummaryProvider = FutureProvider<DashboardSummary>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final DateTime month = ref.watch(dashboardMonthProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return DashboardSummary.empty;
  }

  final int startMs = DateTime(month.year, month.month).millisecondsSinceEpoch;
  final int endMs =
      DateTime(month.year, month.month + 1).millisecondsSinceEpoch;

  final List<TransactionModel> rows =
      await ref.watch(transactionDaoProvider).getTransactions(
            scope: selection.scope,
            projectId: selection.effectiveProjectId,
            startDate: startMs,
            endDate: endMs,
          );

  return summarizeMonth(rows, month: month);
});

/// 上一个月的收支汇总，只用来算环比。
///
/// 【为什么单独查一次而不复用 [dashboardTrendProvider]】走势那个 provider
/// 只把每月净额攒成一个整数列表（它只服务迷你走势），要算「支出环比」
/// 还得知道上月支出总额，得让它多返回两组数、多一条契约。环比只有摘要卡
/// 用，为它多查一个月是最小改动。
///
/// 上月没有任何流水时返回 [DashboardSummary.empty]，界面据此写「上月无数据」
/// 而不是「+100%」—— 0 做分母没有意义。
final dashboardPreviousSummaryProvider =
    FutureProvider<DashboardSummary>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final DateTime month = ref.watch(dashboardMonthProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return DashboardSummary.empty;
  }

  final DateTime previous = DateTime(month.year, month.month - 1);
  final List<TransactionModel> rows =
      await ref.watch(transactionDaoProvider).getTransactions(
            scope: selection.scope,
            projectId: selection.effectiveProjectId,
            startDate: previous.millisecondsSinceEpoch,
            endDate: DateTime(previous.year, previous.month + 1)
                .millisecondsSinceEpoch,
          );

  return summarizeMonth(rows, month: previous);
});

/// 当前视角下的最近流水（首页列表）。
final dashboardRecentProvider =
    FutureProvider<List<TransactionModel>>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return const <TransactionModel>[];
  }

  return ref.watch(transactionDaoProvider).getTransactions(
        scope: selection.scope,
        projectId: selection.effectiveProjectId,
        limit: 50,
      );
});

/// 迷你走势图观察的月数（含当前查看月）。
///
/// 6 个月是刻意选的：再少看不出「这个月是不是反常」，
/// 再多在 56px 宽的点阵里会糊成一条锯齿。
const int kSparklineMonths = 6;

/// 最近 [kSparklineMonths] 个月的净结余（从旧到新，单位分）。
///
/// 跟着视角走（切到项目就看那个项目），跟着 [dashboardMonthProvider] 走 ——
/// 用户翻到 8 月，走势的右端就该是 8 月。
///
/// **一次查库**：区间取「最早那个月的月初」到「当前月的次月初」，
/// 回来再按本地月分桶。查 6 次库在流水上十万条时是 6 倍的 IO，
/// 而分桶本来就是纯内存操作。
final dashboardTrendProvider = FutureProvider<List<int>>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final DateTime month = ref.watch(dashboardMonthProvider);
  ref.watch(ledgerRevisionProvider);

  // 空列表 = 还不知道，界面画一条平线而不是「全是 0 的走势」；
  // 后者会让用户以为这半年一分钱没进出。
  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return const <int>[];
  }

  final DateTime firstMonth =
      DateTime(month.year, month.month - (kSparklineMonths - 1));
  final int startMs = firstMonth.millisecondsSinceEpoch;
  final int endMs =
      DateTime(month.year, month.month + 1).millisecondsSinceEpoch;

  final List<TransactionModel> rows =
      await ref.watch(transactionDaoProvider).getTransactions(
            scope: selection.scope,
            projectId: selection.effectiveProjectId,
            startDate: startMs,
            endDate: endMs,
          );

  final List<int> nets = List<int>.filled(kSparklineMonths, 0);
  for (final TransactionModel t in rows) {
    final DateTime date = DateTime.fromMillisecondsSinceEpoch(t.date);
    // 月份差：跨年由 DateTime 的差值按月归一化，不用手写 12 月边界。
    final int offset =
        (date.year - firstMonth.year) * 12 + (date.month - firstMonth.month);
    if (offset < 0 || offset >= kSparklineMonths) continue;
    switch (t.type) {
      case TransactionType.income:
        nets[offset] += t.amountCents;
      case TransactionType.expense:
        nets[offset] -= t.amountCents;
      case TransactionType.transfer:
        // 转账不改变净资产，混进来会让走势出现无意义的尖峰。
        break;
    }
  }
  return nets;
});

/// 资产结余，**带上加载态**。与视角无关 —— 项目里的钱也是用户的钱。
///
/// 为什么不能只给一个 int：账户列表是 AsyncNotifier，第一次被读之前还没有值，
/// 这时同步算出来的是 0 —— 那是「还没加载」，不是「资产为零」。界面拿到这个
/// 0 就会先画一个 ￥0.00，等库查完再跳成真实数字，肉眼可见地闪一下。
/// 把 AsyncValue 原样往上抛，界面才有机会区分「空」和「还没来」。
final dashboardBalanceAsyncProvider = Provider<AsyncValue<int>>((ref) {
  return ref.watch(accountListNotifierProvider).whenData(totalBalanceCents);
});

/// 资产结余的纯数值。给不关心加载态的调用方（统计、断言）用。
///
/// 未加载完成时返回 0 —— 需要区分这两种情况的界面请用
/// [dashboardBalanceAsyncProvider]。
final dashboardBalanceProvider = Provider<int>((ref) {
  return ref.watch(dashboardBalanceAsyncProvider).valueOrNull ?? 0;
});

/// 账户 id → 名称，列表行显示用。
final accountNameMapProvider = Provider<Map<String, String>>((ref) {
  final List<AccountModel> accounts =
      ref.watch(accountListNotifierProvider).valueOrNull ??
          const <AccountModel>[];
  return <String, String>{
    for (final AccountModel a in accounts) a.id: a.name,
  };
});

/// 分类 id → 分类，列表行取名称与图标。
/// 已归档分类 id 集合（指令 22 三①）。
///
/// 为什么单独给一个 Set 而不是让调用方自己 `map.values.where(...)`：
/// 列表每一行都要判断一次，行数上千时每次都重建一遍集合是纯浪费。
/// 这里只依赖 [categoryMapProvider]，分类一变它自己重算。
final archivedCategoryIdsProvider = Provider<Set<String>>((ref) {
  final Map<String, CategoryModel> categories = ref.watch(categoryMapProvider);
  return <String>{
    for (final CategoryModel c in categories.values)
      if (c.isArchived) c.id,
  };
});

/// 已停用账户 id 集合。停用是账户的「归档」，语义同分类。
final archivedAccountIdsProvider = Provider<Set<String>>((ref) {
  final List<AccountModel> accounts =
      ref.watch(accountListNotifierProvider).valueOrNull ??
          const <AccountModel>[];
  return <String>{
    for (final AccountModel a in accounts)
      if (!a.isActive) a.id,
  };
});

final categoryMapProvider = Provider<Map<String, CategoryModel>>((ref) {
  final List<CategoryModel> categories =
      ref.watch(categoryListNotifierProvider).valueOrNull ??
          const <CategoryModel>[];
  return <String, CategoryModel>{
    for (final CategoryModel c in categories) c.id: c,
  };
});

/// 当前视角 + 当前月份的**全部**流水（不分页）。
///
/// [dashboardSummaryProvider] 只要三个合计数，而日历条要「哪几天记过账、
/// 那天花了多少」—— 这是同一次查询的两种用法。再查一遍库是最省事的做法，
/// 但流水上十万条时首页会同时跑两条同区间的查询。所以这里查一次原始行，
/// 汇总和分桶都从它派生。
final dashboardMonthRowsProvider = FutureProvider<List<TransactionModel>>((
  Ref ref,
) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final DateTime month = ref.watch(dashboardMonthProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return const <TransactionModel>[];
  }

  return ref.watch(transactionDaoProvider).getTransactions(
        scope: selection.scope,
        projectId: selection.effectiveProjectId,
        startDate: DateTime(month.year, month.month).millisecondsSinceEpoch,
        endDate: DateTime(month.year, month.month + 1).millisecondsSinceEpoch,
      );
});

/// 当月逐日的笔数与收支，供首页日历条使用。
///
/// 无论有没有数据都返回满月长度的列表（没有数据的那天 count = 0）：
/// 日历条的格子数是「这个月有几天」，不是「有几天记过账」——
/// 少几格会让整条看起来像被裁掉了一截。
final dashboardDayBucketsProvider = FutureProvider<List<DayBucket>>((
  Ref ref,
) async {
  final DateTime month = ref.watch(dashboardMonthProvider);
  final List<TransactionModel> rows =
      await ref.watch(dashboardMonthRowsProvider.future);
  return bucketMonthByDay(rows, month: month);
});

/// 连续天数最多往回看多少天。
///
/// 连续 730 天以上的人极少，而全表扫描在十万条流水上会让首页首次渲染
/// 明显变慢。到顶时按 730 显示 —— 比为了极端情况让所有人多等一帧划算。
const int kStreakLookbackDays = 730;

/// 连续记账天数。
///
/// 【为什么单独查一次】连续天数要往回看很久，跟「当前月份」无关；
/// 塞进月度 provider 会让翻月份时白算一遍。
final dashboardStreakProvider = FutureProvider<DashboardStreak>((
  Ref ref,
) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return DashboardStreak.empty;
  }

  final DateTime now = DateTime.now();
  final DateTime from = DateTime(
    now.year,
    now.month,
    now.day - kStreakLookbackDays,
  );

  final List<TransactionModel> rows =
      await ref.watch(transactionDaoProvider).getTransactions(
            scope: selection.scope,
            projectId: selection.effectiveProjectId,
            startDate: from.millisecondsSinceEpoch,
          );

  final Set<int> days = <int>{
    for (final TransactionModel t in rows) dayStartMs(t.date),
  };
  return DashboardStreak(
    days: streakDays(days, today: now),
    daysWithEntries: days,
    todayMs: DateTime(now.year, now.month, now.day).millisecondsSinceEpoch,
  );
});
