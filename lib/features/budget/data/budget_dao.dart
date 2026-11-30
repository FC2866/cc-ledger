import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import '../../transactions/data/transaction_dao.dart';
import 'models/budget_models.dart';

/// 预算读写。
///
/// 【两条铁律】
/// 1. 所有金额都是 int 分，进出一律不碰 double。
/// 2. 每一次写入都在事务里 —— 「先删后插」这种组合中途失败会留下
///    「这个月没有分类预算」的空窗，用户看到的是进度条突然全没了。
///
/// 【与 Project Budget 的关系】完全无关。projects.budget_cents 是「这个副业
/// 本轮最多还能花多少」，属于经营核算；这里管的是「这个月我个人打算花多少」，
/// 属于月度计划。两张表不共享任何查询路径，也不互相聚合。
class BudgetDao {
  BudgetDao({Database? database}) : _injected = database;

  final Database? _injected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 读某个月的总额度。没设过返回 null（区别于「设成 0」）。
  Future<BudgetMonthModel?> getMonth(String month) async {
    final rows = await _db.query(
      'budget_months',
      where: 'month = ?',
      whereArgs: <Object?>[month],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BudgetMonthModel.fromMap(rows.first);
  }

  /// 写入或覆盖某个月的总额度。
  ///
  /// 用 INSERT OR REPLACE 而不是「先查再决定 insert/update」：
  /// month 是主键，OR REPLACE 在一条语句里完成 upsert，不存在中间态。
  /// created_at 保留原值（预算的「从哪个月开始设」是历史信息，
  /// 改金额不该把它刷新成今天）。
  Future<void> setMonthLimit({
    required String month,
    required int limitCents,
    int? nowMs,
  }) async {
    if (limitCents < 0) {
      throw ArgumentError.value(limitCents, 'limitCents', '预算不能为负');
    }
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'budget_months',
        // limit_cents 也取出来：日志要写「从多少改到多少」，
        // 光有 created_at 只能记「设成了多少」，事后看不出改没改。
        columns: <String>['created_at', 'limit_cents'],
        where: 'month = ?',
        whereArgs: <Object?>[month],
        limit: 1,
      );
      final int createdAt = existing.isEmpty
          ? now
          : (existing.first['created_at'] as num).toInt();
      await txn.insert(
        'budget_months',
        BudgetMonthModel(
          month: month,
          limitCents: limitCents,
          createdAt: createdAt,
          updatedAt: now,
        ).toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // 预算变更也要留痕：月底对不上账时，「什么时候把额度从 3000 改成
      // 5000」是最常被追问的那一句，而预算表本身只存当前值。
      await OperationLogDao(database: txn).write(
        OperationLogModel.create(
          action: OperationAction.budgetSet,
          targetType: OperationTarget.budget,
          targetId: month,
          summary: OperationLogText.budgetChanged(
            month: month,
            scope: '本月总额度',
            limitCents: limitCents,
          ),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'month': month,
            'limit_cents': limitCents,
            'previous_cents': existing.isEmpty
                ? null
                : (existing.first['limit_cents'] as num?)?.toInt(),
          }),
          amountCents: limitCents,
          nowMs: now,
        ),
      );
    });
  }

  /// 某个月全部分类预算，按金额从大到小。
  ///
  /// 不 JOIN categories：预算页要的是「设了哪些」，分类名由调用方拿
  /// categoryMapProvider 拼；JOIN 进来反而要在归档分类上做一次判断。
  Future<List<CategoryBudgetModel>> getCategoryBudgets(String month) async {
    final rows = await _db.query(
      'category_budgets',
      where: 'month = ?',
      whereArgs: <Object?>[month],
      orderBy: 'limit_cents DESC, created_at ASC',
    );
    return rows.map(CategoryBudgetModel.fromMap).toList(growable: false);
  }

  /// 设置（或覆盖）一个分类的月度上限。
  Future<void> setCategoryBudget({
    required String month,
    required String categoryId,
    required int limitCents,
    int? nowMs,
  }) async {
    if (limitCents < 0) {
      throw ArgumentError.value(limitCents, 'limitCents', '预算不能为负');
    }
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'category_budgets',
        where: 'month = ? AND category_id = ?',
        whereArgs: <Object?>[month, categoryId],
        limit: 1,
      );
      if (existing.isEmpty) {
        await txn.insert(
          'category_budgets',
          CategoryBudgetModel.create(
            month: month,
            categoryId: categoryId,
            limitCents: limitCents,
            nowMs: now,
          ).toMap(),
        );
        await _logCategoryBudget(txn, month, categoryId, limitCents, null, now);
        return;
      }
      // 复用原 id 与原 created_at：这一行还是同一份预算，只是数字变了。
      final CategoryBudgetModel old =
          CategoryBudgetModel.fromMap(existing.first);
      await txn.update(
        'category_budgets',
        <String, Object?>{
          'limit_cents': limitCents,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[old.id],
      );
      await _logCategoryBudget(
        txn,
        month,
        categoryId,
        limitCents,
        old.limitCents,
        now,
      );
    });
  }

  /// 分类预算变更的日志。分类名现查：日志要读得通，而不是显示一串 uuid。
  Future<void> _logCategoryBudget(
    Transaction txn,
    String month,
    String categoryId,
    int limitCents,
    int? previousCents,
    int now,
  ) async {
    final rows = await txn.query(
      'categories',
      columns: <String>['name'],
      where: 'id = ?',
      whereArgs: <Object?>[categoryId],
      limit: 1,
    );
    final String scope =
        rows.isEmpty ? '某个分类' : '「' + (rows.first['name'] as String) + '」的分类上限';
    await OperationLogDao(database: txn).write(
      OperationLogModel.create(
        action: OperationAction.budgetSet,
        targetType: OperationTarget.budget,
        targetId: month,
        summary: OperationLogText.budgetChanged(
          month: month,
          scope: scope,
          limitCents: limitCents,
        ),
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'month': month,
          'category_id': categoryId,
          'limit_cents': limitCents,
          'previous_cents': previousCents,
        }),
        amountCents: limitCents,
        nowMs: now,
      ),
    );
  }

  /// 删掉一个分类的月度上限。
  ///
  /// 与写入一样包在事务里：删了行但日志没写上的话，事后没人说得清
  /// 「这个分类的预算是什么时候没的」。
  Future<int> deleteCategoryBudget({
    required String month,
    required String categoryId,
    int? nowMs,
  }) async {
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    var removed = 0;
    await _db.transaction((txn) async {
      removed = await txn.delete(
        'category_budgets',
        where: 'month = ? AND category_id = ?',
        whereArgs: <Object?>[month, categoryId],
      );
      if (removed > 0) {
        await _logCategoryBudget(txn, month, categoryId, 0, null, now);
      }
    });
    return removed;
  }

  /// 这个月实际花了多少（只算支出，转账与收入不计）。
  ///
  /// 【为什么用 SQL 聚合而不是捞回来算】首页环形与预算页每一帧都要读它，
  /// 捞回几千行只为求一个和，冷启动时能明显卡一下。SQLite 的 SUM 走
  /// idx_transactions_date，只碰一个区间。
  ///
  /// [scope] 与流水页同口径：个人日常视角只算 project_id IS NULL 的那些，
  /// 否则预算会把副业的进货算进「这个月我花了多少」，两本账搅在一起。
  Future<int> spentCents({
    required String month,
    LedgerScope scope = LedgerScope.all,
    String? projectId,
  }) async {
    final DateTime start = BudgetMonthModel.parseMonthKey(month);
    final DateTime end = start.month == 12
        ? DateTime(start.year + 1)
        : DateTime(start.year, start.month + 1);
    final StringBuffer where = StringBuffer("type = 'expense'");
    final List<Object?> args = <Object?>[];
    switch (scope) {
      case LedgerScope.personal:
        where.write(' AND project_id IS NULL');
      case LedgerScope.all:
        break;
      case LedgerScope.project:
        if (projectId == null || projectId.isEmpty) {
          throw ArgumentError.notNull('projectId');
        }
        where.write(' AND project_id = ?');
        args.add(projectId);
    }
    where.write(' AND date >= ? AND date < ?');
    args
      ..add(start.millisecondsSinceEpoch)
      ..add(end.millisecondsSinceEpoch);
    final rows = await _db.rawQuery(
      'SELECT SUM(amount) AS s FROM transactions WHERE $where',
      args,
    );
    return (rows.first['s'] as num?)?.toInt() ?? 0;
  }

  /// 某个月每个分类实际花了多少（分类预算进度用）。
  ///
  /// 只回支出、只回挂了分类的行：未分类的支出算得进总预算，
  /// 但没有分类预算可挂，所以不进这张表。
  Future<Map<String, int>> spentByCategory({
    required String month,
    LedgerScope scope = LedgerScope.all,
    String? projectId,
  }) async {
    final DateTime start = BudgetMonthModel.parseMonthKey(month);
    final DateTime end = start.month == 12
        ? DateTime(start.year + 1)
        : DateTime(start.year, start.month + 1);
    final StringBuffer where =
        StringBuffer("type = 'expense' AND category_id IS NOT NULL");
    final List<Object?> args = <Object?>[];
    switch (scope) {
      case LedgerScope.personal:
        where.write(' AND project_id IS NULL');
      case LedgerScope.all:
        break;
      case LedgerScope.project:
        if (projectId == null || projectId.isEmpty) {
          throw ArgumentError.notNull('projectId');
        }
        where.write(' AND project_id = ?');
        args.add(projectId);
    }
    where.write(' AND date >= ? AND date < ?');
    args
      ..add(start.millisecondsSinceEpoch)
      ..add(end.millisecondsSinceEpoch);
    final rows = await _db.rawQuery(
      'SELECT category_id AS cid, SUM(amount) AS s FROM transactions '
      'WHERE $where GROUP BY category_id',
      args,
    );
    final Map<String, int> result = <String, int>{};
    for (final row in rows) {
      final String? cid = row['cid'] as String?;
      if (cid == null) continue;
      result[cid] = (row['s'] as num?)?.toInt() ?? 0;
    }
    return result;
  }
}
