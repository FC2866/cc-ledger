import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import 'models/recurring_draft_model.dart';

/// 周期账单待确认草稿的读写（指令 23 二②）。
///
/// 这一层**不碰账户余额**：草稿是「还没发生」的账，碰余额就等于
/// 提前扣钱。真正的余额变动只有一条路径 —— 确认时调
/// TransactionDao.insertTransaction，那里的事务里会同步改 balance。
class RecurringDraftDao {
  RecurringDraftDao({Database? database}) : _injected = database;

  final Database? _injected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 全部草稿，按到期时刻升序（早该确认的排前面）。
  Future<List<RecurringDraftModel>> getAll({bool onlyPending = true}) async {
    final List<Map<String, Object?>> rows = await _db.query(
      'recurring_drafts',
      where: onlyPending ? 'status = ?' : null,
      whereArgs: onlyPending ? <Object?>[DraftStatus.pending.value] : null,
      orderBy: 'due_at ASC, created_at ASC',
    );
    return rows.map(RecurringDraftModel.fromMap).toList(growable: false);
  }

  Future<RecurringDraftModel?> getById(String id) async {
    final List<Map<String, Object?>> rows = await _db.query(
      'recurring_drafts',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RecurringDraftModel.fromMap(rows.first);
  }

  Future<RecurringDraftModel> insert(RecurringDraftModel draft) async {
    await _db.insert('recurring_drafts', draft.toMap());
    return draft;
  }

  Future<void> update(RecurringDraftModel draft) async {
    await _db.update(
      'recurring_drafts',
      draft.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[draft.id],
    );
  }

  Future<int> delete(String id) {
    return _db.delete(
      'recurring_drafts',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 批量删除（确认后清掉、或批量忽略）。
  ///
  /// 整批一个事务：确认 10 笔时中途失败留下半批草稿，
  /// 用户再点一次「全部确认」就会重复记账。
  Future<int> deleteMany(Iterable<String> ids) async {
    final List<String> list = ids.toList(growable: false);
    if (list.isEmpty) return 0;
    final String placeholders =
        List<String>.filled(list.length, '?').join(', ');
    return _db.transaction<int>((Transaction txn) {
      return txn.delete(
        'recurring_drafts',
        where: 'id IN (' + placeholders + ')',
        whereArgs: list,
      );
    });
  }

  /// 这一期是否已经有草稿（同计划 + 同到期时刻）。
  ///
  /// 首页每次进入都会尝试「把到期的计划铺成草稿」，没有这道判断
  /// 就会每次都多插一条，列表越滚越长。
  Future<bool> existsForPlan(String planId, int dueAt) async {
    final List<Map<String, Object?>> rows = await _db.query(
      'recurring_drafts',
      columns: <String>['id'],
      where: 'plan_id = ? AND due_at = ?',
      whereArgs: <Object?>[planId, dueAt],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<int> countPending() async {
    final List<Map<String, Object?>> rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM recurring_drafts WHERE status = ?',
      <Object?>[DraftStatus.pending.value],
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 同一天、同一归属项目、金额接近的**已入账**流水条数。
  ///
  /// 用来在记账页给一句温和提示（「今天已经在这个项目记过 ￥320」），
  /// 不阻止保存 —— 摆摊一天进两趟货是正常的，只提示不拦。
  Future<int> countSimilarTransactions({
    required int dayStartMs,
    required int dayEndMs,
    String? projectId,
    required int amountCents,
  }) async {
    final int lower = (amountCents * 0.9).round();
    final int upper = (amountCents * 1.1).round();
    final String projectClause =
        projectId == null ? 'project_id IS NULL' : 'project_id = ?';
    final List<Object?> args = <Object?>[
      dayStartMs,
      dayEndMs,
      lower,
      upper,
      if (projectId != null) projectId,
    ];
    final List<Map<String, Object?>> rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM transactions '
              'WHERE type = ? AND date >= ? AND date < ? '
              'AND amount BETWEEN ? AND ? AND ' +
          projectClause,
      <Object?>['expense', ...args],
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 清空（快照回滚后草稿表不在备份范围内，需要一并清掉）。
  Future<int> clear() => _db.delete('recurring_drafts');
}
