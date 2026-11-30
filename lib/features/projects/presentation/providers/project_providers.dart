import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/data/transaction_dao.dart';
import '../../data/models/project_model.dart';
import '../../domain/project_calculator.dart';

/// 进行中的专项项目列表。
class ProjectListNotifier extends AsyncNotifier<List<ProjectModel>> {
  @override
  Future<List<ProjectModel>> build() async {
    return ref.watch(projectDaoProvider).getActive();
  }

  Future<void> addProject(ProjectModel project) async {
    await ref.read(projectDaoProvider).insert(project, writeLog: true);
    _afterWrite();
  }

  /// 归档而不是删除：历史流水仍指向这个项目。
  Future<void> archiveProject(String projectId) async {
    await ref.read(projectDaoProvider).archive(projectId, writeLog: true);
    _afterWrite();
  }

  /// 取消归档（指令 10 的「归档/激活」双向开关）。
  ///
  /// 不用 insert/update 全字段写回：详情页手里的 ProjectModel 可能是几百毫秒前
  /// 读到的，整行覆盖会把期间别处改过的字段（比如 include_in_global）打回去。
  /// 只写 status 一列，语义最小。
  Future<void> unarchiveProject(String projectId) async {
    await ref
        .read(projectDaoProvider)
        .setStatus(projectId, ProjectStatus.active, writeLog: true);
    _afterWrite();
  }

  /// 改名字 / 改初始投入（指令 10 的编辑弹窗）。
  ///
  /// 写完 [_afterWrite] 会 bump 账目版本号 —— 初始投入变了，
  /// projectMetricsFamily 与 projectMetricsAllProvider 都会重算回本进度，
  /// 这正是「改投入立刻反映到进度条」的机制，不需要页面自己刷新。
  Future<void> updateProject(ProjectModel project) async {
    await ref.read(projectDaoProvider).update(project, writeLog: true);
    _afterWrite();
  }

  /// 「计入全局总概览」开关。
  ///
  /// 这一列影响的是汇总口径（模式 B），不是流水本身，所以只写一列 + bump。
  Future<void> setIncludeInGlobal(String projectId, bool value) async {
    await ref
        .read(projectDaoProvider)
        .setIncludeInGlobal(projectId, value, writeLog: true);
    _afterWrite();
  }

  void _afterWrite() {
    ref.invalidateSelf();
    ref.read(ledgerRevisionProvider.notifier).bump();
  }
}

final projectListNotifierProvider =
    AsyncNotifierProvider<ProjectListNotifier, List<ProjectModel>>(
  ProjectListNotifier.new,
);

/// 已归档的项目（V12 批 1）。
///
/// 【为什么单独一个 provider 而不是把 ProjectListNotifier 改成返回全部】
/// 那个 Notifier 的返回值被看板、概览条、三处测试直接依赖，「active 列表」
/// 是它的契约。为了多一个分区去改契约，等于把一次纯增量的改动变成
/// 四五个调用点的连带返工 —— 而归档列表是个纯粹的只读派生量，
/// 一个 FutureProvider 就够。
///
/// 【为什么要这个分区】归档之后项目在看板上消失、详情页进不去，
/// unarchiveProject() 早就写好却没有入口 —— 用户唯一能确认「它还在」
/// 的地方是数据管理页的一个数字。归档的本意是「先收起来」，
/// 不是「删掉」，收起来的东西得有地方能翻出来。
final archivedProjectListProvider =
    FutureProvider<List<ProjectModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final List<ProjectModel> all = await ref.watch(projectDaoProvider).getAll();
  return all.where((ProjectModel p) => !p.isActive).toList(growable: false);
});

/// 单个项目的盈亏指标。
///
/// 刻意**不** watch `projectListNotifierProvider`：
/// 1. 已归档项目不在 active 列表里，但从项目详情页/历史页仍要能查它的指标；
/// 2. 项目列表里任何一个项目改名，不该让所有项目的指标全部重算。
///
/// 数据源是 `getById`（单条查询）+ `getByProject`（走 project_id 索引），
/// 计算本身交给纯函数 ProjectCalculator。
final projectMetricsFamily =
    FutureProvider.family<ProjectMetrics, String>((ref, projectId) async {
  ref.watch(ledgerRevisionProvider);

  final project = await ref.watch(projectDaoProvider).getById(projectId);
  if (project == null) {
    throw StateError('项目不存在：$projectId');
  }

  final transactions =
      await ref.watch(transactionDaoProvider).getByProject(projectId);
  return const ProjectCalculator().calculate(
    project: project,
    transactions: transactions,
  );
});

/// 单个项目本体（详情页标题、归档状态、开关值都从这里读）。
///
/// 为什么不用 projectListNotifierProvider 里 find 一个：
/// 已归档项目不在 active 列表里，而详情页恰好要能显示「已归档」状态并允许取消归档。
final projectByIdProvider =
    FutureProvider.family<ProjectModel?, String>((ref, projectId) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(projectDaoProvider).getById(projectId);
});

/// 某个项目自己的流水（详情页下半部分）。
///
/// 刻意**不**复用 transactionListNotifierProvider：那个 Notifier 跟着全局视角走，
/// 从项目详情页点进去记账会把全局视角改成这个项目，退出后首页就串味了。
/// 这里直接按 project_id 查，页面关掉即销毁，不污染任何全局状态。
final projectTransactionsProvider =
    FutureProvider.family<List<TransactionModel>, String>(
  (ref, projectId) async {
    ref.watch(ledgerRevisionProvider);
    return ref.watch(transactionDaoProvider).getByProject(projectId);
  },
);

/// 项目看板用：一次性把「所有进行中项目」的指标算出来。
///
/// 刻意跟 [projectMetricsFamily] 分开：
/// - 看板页要的是**一次查询、一次分组**，避免 N 个项目打 N 次库；
/// - 单项目详情页仍然用 family，只要那一个项目的数。
///
/// 取的是全量流水（[LedgerScope.all]），因为项目流水本来就带 project_id，
/// 交给 [ProjectCalculator.calculateAll] 按 project_id 分组即可。
final projectMetricsAllProvider =
    FutureProvider<Map<String, ProjectMetrics>>((ref) async {
  ref.watch(ledgerRevisionProvider);

  final projects = await ref.watch(projectListNotifierProvider.future);
  if (projects.isEmpty) return const <String, ProjectMetrics>{};

  final transactions = await ref
      .watch(transactionDaoProvider)
      .getTransactions(scope: LedgerScope.all);
  return const ProjectCalculator().calculateAll(
    projects: projects,
    transactions: transactions,
  );
});
