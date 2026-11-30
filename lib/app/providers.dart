import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../core/database/app_database.dart';
import '../core/export/csv_import_service.dart';
import '../features/budget/data/budget_dao.dart';
import '../features/logs/data/operation_log_dao.dart';
import '../features/projects/data/project_dao.dart';
import '../features/transactions/data/account_dao.dart';
import '../features/transactions/data/category_dao.dart';
import '../features/transactions/data/recurring_draft_dao.dart';
import '../features/transactions/data/recurring_plan_dao.dart';
import '../features/transactions/data/snapshot_dao.dart';
import '../features/transactions/data/template_dao.dart';
import '../features/transactions/data/transaction_dao.dart';

/// 数据库句柄。
///
/// 生产环境由 `main()` 里的 `await AppDatabase.instance.open()` 先打开连接，
/// 这里只把单例暴露成可注入的 Provider。
///
/// **Provider 层没有任何一处直接写 `AppDatabase.instance.db`** —— 这是
/// `ProviderContainer` 能测的前提：测试里一行
/// `databaseProvider.overrideWithValue(内存库)` 就能把整棵树换到内存库上。
final databaseProvider = Provider<Database>((ref) => AppDatabase.instance.db);

final accountDaoProvider = Provider<AccountDao>((ref) {
  return AccountDao(database: ref.watch(databaseProvider));
});

final categoryDaoProvider = Provider<CategoryDao>((ref) {
  return CategoryDao(database: ref.watch(databaseProvider));
});

final projectDaoProvider = Provider<ProjectDao>((ref) {
  return ProjectDao(database: ref.watch(databaseProvider));
});

final transactionDaoProvider = Provider<TransactionDao>((ref) {
  return TransactionDao(database: ref.watch(databaseProvider));
});

/// CSV 导入（V10 二）。
///
/// 复用上面几个 DAO，不自己拿库：导入要认账户 / 分类 / 项目的名字，
/// 那三份读逻辑没有理由再写一遍。
final csvImportServiceProvider = Provider<CsvImportService>((ref) {
  return CsvImportService(
    database: ref.watch(databaseProvider),
    transactions: ref.watch(transactionDaoProvider),
    accounts: ref.watch(accountDaoProvider),
    categories: ref.watch(categoryDaoProvider),
    projects: ref.watch(projectDaoProvider),
  );
});

/// 快捷模板（指令 22）。
final templateDaoProvider = Provider<TemplateDao>((ref) {
  return TemplateDao(database: ref.watch(databaseProvider));
});

/// 周期账单计划（指令 22）。
final recurringPlanDaoProvider = Provider<RecurringPlanDao>((ref) {
  return RecurringPlanDao(database: ref.watch(databaseProvider));
});

/// 周期账单待确认草稿（指令 23 二②）。
///
/// 与计划 DAO 分开：计划是规则表，草稿是「某一期具体要记的钱」，
/// 两者读写节奏完全不同（草稿每次进首页都要刷）。
final recurringDraftDaoProvider = Provider<RecurringDraftDao>((ref) {
  return RecurringDraftDao(database: ref.watch(databaseProvider));
});

/// 本地快照（指令 22）。
final snapshotDaoProvider = Provider<SnapshotDao>((ref) {
  return SnapshotDao(database: ref.watch(databaseProvider));
});

/// 月度预算（V8）。
///
/// 与 [projectDaoProvider] 分开是刻意的：项目预算（projects.budget_cents）
/// 是经营核算，「这个副业本轮最多还能花多少」；这里管的是月度生活计划。
/// 两者共用一张表或一个 DAO，早晚会被误聚合成一个数。
final budgetDaoProvider = Provider<BudgetDao>((ref) {
  return BudgetDao(database: ref.watch(databaseProvider));
});

/// 本地操作日志（V9 二）。
///
/// 只读多、写少：日志由各个写路径在自己的事务里顺手写，从不单独开事务。
final operationLogDaoProvider = Provider<OperationLogDao>((ref) {
  return OperationLogDao(database: ref.watch(databaseProvider));
});

/// 「现在」的毫秒时间戳。
///
/// 直接写 `DateTime.now()` 的地方没法测：周期账单「今天到期」这种断言
/// 会因为跑测试的钟点不同而红绿不定。把时钟做成可覆盖的函数，
/// 测试里 override 成固定时刻即可。
final nowMsProvider = Provider<int Function()>((ref) {
  return () => DateTime.now().millisecondsSinceEpoch;
});

/// 账目数据版本号。
///
/// 任何「写」成功后 +1。所有**派生**状态（账户余额、项目盈亏）watch 它来刷新，
/// 这样写操作不需要知道有哪些下游 —— 加一个新看板不必回来改写入方。
///
/// 流水列表**不** watch 它：那个 Notifier 自己就是写入方，用
/// `ref.invalidateSelf()` 精确刷新自己，避免一次写入触发两次查询。
class LedgerRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final ledgerRevisionProvider =
    NotifierProvider<LedgerRevision, int>(LedgerRevision.new);

/// 当前账本视角的完整选择：只看哪一档 + 项目视角下是哪个项目。
///
/// 单独的 `LedgerScope` 枚举装不下 projectId，而「project 模式但没给 id」
/// 是一个必须被拦住的非法态 —— 所以把两者合成一个不可变值。
@immutable
class LedgerScopeSelection {
  const LedgerScopeSelection.personal()
      : scope = LedgerScope.personal,
        projectId = null;

  const LedgerScopeSelection.all()
      : scope = LedgerScope.all,
        projectId = null;

  const LedgerScopeSelection.project(this.projectId)
      : scope = LedgerScope.project;

  final LedgerScope scope;

  /// 仅 [scope] == LedgerScope.project 时非空。
  final String? projectId;

  bool get isProjectMode => scope == LedgerScope.project;

  /// 给 DAO 用的兜底：非项目视角时把 projectId 抹成 null，
  /// 防止上一个项目的 id 漏进下一次查询。
  String? get effectiveProjectId => isProjectMode ? projectId : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LedgerScopeSelection &&
          other.scope == scope &&
          other.projectId == projectId);

  @override
  int get hashCode => Object.hash(scope, projectId);

  @override
  String toString() =>
      'LedgerScopeSelection(scope: ${scope.name}, projectId: $projectId)';
}

/// 全局三视角过滤器。
class ActiveLedgerScope extends Notifier<LedgerScopeSelection> {
  @override
  LedgerScopeSelection build() => const LedgerScopeSelection.personal();

  /// 切换视角。
  ///
  /// 切到 [LedgerScope.project] 时必须已经有 projectId，否则抛
  /// [ArgumentError] —— 静默退化成「全盘」会让用户在项目详情页看到全盘数字，
  /// 而且没有任何提示，属于最难查的那类 bug。
  void setScope(LedgerScope newScope) {
    switch (newScope) {
      case LedgerScope.personal:
        state = const LedgerScopeSelection.personal();
      case LedgerScope.all:
        state = const LedgerScopeSelection.all();
      case LedgerScope.project:
        final current = state.projectId;
        if (current == null || current.isEmpty) {
          throw ArgumentError.notNull(
            'projectId（切到项目视角前必须先 selectProject 指定项目）',
          );
        }
        state = LedgerScopeSelection.project(current);
    }
  }

  /// 直接进入某个项目的视角。
  void selectProject(String projectId) {
    if (projectId.isEmpty) {
      throw ArgumentError.value(projectId, 'projectId', '项目 id 不能为空');
    }
    state = LedgerScopeSelection.project(projectId);
  }

  /// 回到默认的个人日常视角。
  void reset() => state = const LedgerScopeSelection.personal();
}

final activeLedgerScopeProvider =
    NotifierProvider<ActiveLedgerScope, LedgerScopeSelection>(
  ActiveLedgerScope.new,
);
