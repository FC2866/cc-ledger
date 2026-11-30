import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import 'models/project_model.dart';

/// 项目累计收支的聚合结果，单位全部是「分」。
class ProjectAggregate {
  const ProjectAggregate({
    required this.incomeCents,
    required this.expenseCents,
  });

  const ProjectAggregate.empty()
      : incomeCents = 0,
        expenseCents = 0;

  final int incomeCents;
  final int expenseCents;

  /// 净收益 = 累计收入 - 累计支出。可为负。
  int get netCents => incomeCents - expenseCents;

  @override
  String toString() =>
      'ProjectAggregate(income: $incomeCents, expense: $expenseCents, net: $netCents)';
}

/// 专项项目数据访问层。
///
/// 聚合计算全部下推给 SQLite：项目一旦有几千条流水，把明细全查出来在 Dart 里
/// 累加既慢又占内存，而 SUM 走索引是常数级。
class ProjectDao {
  /// [database] 收 [DatabaseExecutor] 而不是 [Database]（V22 L11）：
  /// 写操作要连带写一条操作日志，两者必须落在同一个事务里。
  /// 传进来的若是 [Database]，DAO 自己开事务；若是 [Transaction]，
  /// 说明调用方已经在事务里，直接在其中执行 —— 嵌套开事务会抛。
  ProjectDao({DatabaseExecutor? database}) : _injected = database;

  final DatabaseExecutor? _injected;

  DatabaseExecutor get _db => _injected ?? AppDatabase.instance.db;

  /// 全部项目，进行中在前，按创建时间倒序。
  Future<List<ProjectModel>> getAll() async {
    final rows = await _db.query(
      'projects',
      orderBy: "CASE status WHEN 'active' THEN 0 ELSE 1 END, created_at DESC",
    );
    return rows.map(ProjectModel.fromMap).toList(growable: false);
  }

  /// 只查进行中的项目（新建交易时的项目选择器用这个）。
  Future<List<ProjectModel>> getActive() async {
    final rows = await _db.query(
      'projects',
      where: 'status = ?',
      whereArgs: <Object?>['active'],
      orderBy: 'created_at DESC',
    );
    return rows.map(ProjectModel.fromMap).toList(growable: false);
  }

  /// 项目总数（家底页用）。含已归档：家底报的是「库里有多少个项目」。
  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM projects');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<ProjectModel?> getById(String id) async {
    final rows = await _db.query(
      'projects',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ProjectModel.fromMap(rows.first);
  }

  /// 新建项目（V22 L11 起写操作日志）。
  Future<int> insert(ProjectModel project,
      {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((ProjectDao dao) async {
      final int rows = await dao._db.insert('projects', project.toMap());
      if (!writeLog) return rows;
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.create,
          targetType: OperationTarget.project,
          targetId: project.id,
          summary: OperationLogText.projectCreated(project.name),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': project.name,
            'initial_investment_cents': project.initialInvestmentCents,
            'budget_cents': project.budgetCents,
            'profit_target_cents': project.profitTargetCents,
            'break_even_basis': project.breakEvenBasis.value,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 改项目（V22 L11）。只把真的变了的字段写进日志。
  ///
  /// 不比较 status 与 include_in_global：它们各有专门的开关方法
  /// （[setStatus] / [setIncludeInGlobal]），混进「改了项目的名称」里
  /// 会让同一次点击留下两条日志。
  Future<int> update(ProjectModel project,
      {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((ProjectDao dao) async {
      final ProjectModel? before =
          writeLog ? await dao.getById(project.id) : null;
      final int rows = await dao._db.update(
        'projects',
        project.toMap(),
        where: 'id = ?',
        whereArgs: <Object?>[project.id],
      );
      if (!writeLog || before == null || rows == 0) return rows;

      final List<String> fields = <String>[];
      if (before.name != project.name) fields.add('名称');
      if (before.initialInvestmentCents != project.initialInvestmentCents) {
        fields.add('初始投入');
      }
      if (before.budgetCents != project.budgetCents) fields.add('预算');
      if (before.profitTargetCents != project.profitTargetCents) {
        fields.add('目标收益');
      }
      if (before.breakEvenBasis != project.breakEvenBasis) fields.add('盈亏口径');
      if (fields.isEmpty) return rows;

      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.project,
          targetId: project.id,
          summary: OperationLogText.projectUpdated(before.name, fields),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'fields': fields,
            'before': <String, Object?>{
              'name': before.name,
              'budget_cents': before.budgetCents,
              'profit_target_cents': before.profitTargetCents,
            },
            'after': <String, Object?>{
              'name': project.name,
              'budget_cents': project.budgetCents,
              'profit_target_cents': project.profitTargetCents,
            },
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 归档而不是删除：历史流水仍指向它，删了会破坏账目可追溯性。
  Future<int> archive(String projectId, {bool writeLog = false, int? nowMs}) =>
      setStatus(
        projectId,
        ProjectStatus.archived,
        writeLog: writeLog,
        nowMs: nowMs,
      );

  /// 只改状态列（归档 / 取消归档）。
  ///
  /// 和 [archive] 的区别：archive 是单向的语义糖，这里是详情页那个双向开关用的。
  /// 两者都只写一列，绝不整行覆盖 —— 详情页手里的模型可能是旧的。
  Future<int> setStatus(
    String projectId,
    ProjectStatus status, {
    bool writeLog = false,
    int? nowMs,
  }) {
    return _inTransaction<int>((ProjectDao dao) async {
      final int rows = await dao._db.update(
        'projects',
        <String, Object?>{'status': status.value},
        where: 'id = ?',
        whereArgs: <Object?>[projectId],
      );
      if (!writeLog || rows == 0) return rows;
      final ProjectModel? row = await dao.getById(projectId);
      final String name = row?.name ?? '项目';
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.project,
          targetId: projectId,
          summary: OperationLogText.projectArchived(
            name,
            status == ProjectStatus.archived,
          ),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': name,
            'status': status.value,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 只改「计入全局」列。
  Future<int> setIncludeInGlobal(
    String projectId,
    bool value, {
    bool writeLog = false,
    int? nowMs,
  }) {
    return _inTransaction<int>((ProjectDao dao) async {
      final int rows = await dao._db.update(
        'projects',
        <String, Object?>{'include_in_global': value ? 1 : 0},
        where: 'id = ?',
        whereArgs: <Object?>[projectId],
      );
      if (!writeLog || rows == 0) return rows;
      final ProjectModel? row = await dao.getById(projectId);
      final String name = row?.name ?? '项目';
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.project,
          targetId: projectId,
          summary: OperationLogText.projectScopeChanged(name, value),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': name,
            'include_in_global': value,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 删除项目（V22 L11）。名字删前读一次，日志里不能只剩 uuid。
  Future<int> delete(String projectId, {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((ProjectDao dao) async {
      final ProjectModel? before =
          writeLog ? await dao.getById(projectId) : null;
      final int rows = await dao._db.delete(
        'projects',
        where: 'id = ?',
        whereArgs: <Object?>[projectId],
      );
      if (!writeLog || rows == 0) return rows;
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.delete,
          targetType: OperationTarget.project,
          targetId: projectId,
          summary: OperationLogText.projectDeleted(before?.name ?? '项目'),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': before?.name,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 有 [Database] 就开事务，只有 [Transaction] 时直接在其中执行。
  Future<T> _inTransaction<T>(Future<T> Function(ProjectDao dao) body) {
    final DatabaseExecutor executor = _db;
    if (executor is Database) {
      return executor.transaction<T>(
        (Transaction txn) => body(ProjectDao(database: txn)),
      );
    }
    return body(this);
  }

  /// 统计某项目的累计收入/支出。
  ///
  /// 转账不计入：transfer 只是账户间搬钱，不是经营收入或成本。
  Future<ProjectAggregate> aggregate(String projectId) async {
    final rows = await _db.rawQuery(
      '''
SELECT
  COALESCE(SUM(CASE WHEN type = 'income' THEN amount ELSE 0 END), 0) AS income_cents,
  COALESCE(SUM(CASE WHEN type = 'expense' THEN amount ELSE 0 END), 0) AS expense_cents
FROM transactions
WHERE project_id = ?''',
      <Object?>[projectId],
    );
    if (rows.isEmpty) return const ProjectAggregate.empty();
    final row = rows.first;
    return ProjectAggregate(
      incomeCents: (row['income_cents'] as num?)?.toInt() ?? 0,
      expenseCents: (row['expense_cents'] as num?)?.toInt() ?? 0,
    );
  }

  /// 批量统计多个项目的累计收支，一次查询搞定（列表页用，避免 N+1）。
  Future<Map<String, ProjectAggregate>> aggregateAll() async {
    final rows = await _db.rawQuery(
      '''
SELECT
  project_id,
  COALESCE(SUM(CASE WHEN type = 'income' THEN amount ELSE 0 END), 0) AS income_cents,
  COALESCE(SUM(CASE WHEN type = 'expense' THEN amount ELSE 0 END), 0) AS expense_cents
FROM transactions
WHERE project_id IS NOT NULL
GROUP BY project_id''',
    );
    final result = <String, ProjectAggregate>{};
    for (final row in rows) {
      final id = row['project_id'] as String?;
      if (id == null) continue;
      result[id] = ProjectAggregate(
        incomeCents: (row['income_cents'] as num?)?.toInt() ?? 0,
        expenseCents: (row['expense_cents'] as num?)?.toInt() ?? 0,
      );
    }
    return result;
  }
}
