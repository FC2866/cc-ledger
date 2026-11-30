import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import 'models/operation_log_model.dart';

/// 日志条数上限：超过这个数就按时间从旧到新裁掉。
///
/// 单独抽成常量而不是只写在 [OperationLogDao.prune] 的默认参数里：
/// 家底页要拿它判断「是不是已经到头了」，UI 层和 DAO 层认的必须是同一个数。
const int kLogArchiveLimit = 2000;

/// 操作日志读写。
///
/// 【铁律：写日志必须传 executor】
/// 所有写操作都会在业务事务里调用本 DAO，事务对象由调用方传进来。
/// 如果这里自己去拿 AppDatabase.instance.db，日志会落在事务外 ——
/// 业务回滚了、日志留下了，用户看到「已删除」但东西还在。
///
/// 所以构造函数吃 DatabaseExecutor（Transaction 也实现了它），而不是 Database。
class OperationLogDao {
  OperationLogDao({DatabaseExecutor? database}) : _injected = database;

  final DatabaseExecutor? _injected;

  DatabaseExecutor get _db => _injected ?? AppDatabase.instance.db;

  /// 写一条日志。返回受影响行数（正常为 1）。
  Future<int> write(OperationLogModel log) =>
      _db.insert('operation_logs', log.toMap());

  /// 最近 limit 条，新的在前。
  Future<List<OperationLogModel>> list({int limit = 200}) async {
    final rows = await _db.query(
      'operation_logs',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(OperationLogModel.fromMap).toList(growable: false);
  }

  /// 按动作筛选。null 表示不筛。
  Future<List<OperationLogModel>> listByAction({
    OperationAction? action,
    int limit = 200,
  }) async {
    final rows = await _db.query(
      'operation_logs',
      where: action == null ? null : 'action = ?',
      whereArgs: action == null ? null : <Object?>[action.value],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(OperationLogModel.fromMap).toList(growable: false);
  }

  /// 按「动作 / 对象类别 / 时间窗口」组合筛选（V22 L10），新的在前。
  ///
  /// 【为什么 where 用列表拼而不是写死三套 SQL】三个条件各自可空，
  /// 组合起来八种写法；拼 where 串只有一个分支点，加第四个维度时
  /// 也只多三行。参数全部走 whereArgs 占位符，不拼值。
  Future<List<OperationLogModel>> listFiltered({
    OperationAction? action,
    OperationTarget? targetType,
    int? sinceMs,
    int limit = 200,
  }) async {
    final List<String> clauses = <String>[];
    final List<Object?> args = <Object?>[];
    if (action != null) {
      clauses.add('action = ?');
      args.add(action.value);
    }
    if (targetType != null) {
      clauses.add('target_type = ?');
      args.add(targetType.value);
    }
    if (sinceMs != null) {
      clauses.add('created_at >= ?');
      args.add(sinceMs);
    }
    final rows = await _db.query(
      'operation_logs',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(OperationLogModel.fromMap).toList(growable: false);
  }

  /// 同 [listFiltered] 的条数（筛选后空态要说「这几天没有这类操作」，
  /// 不能拿全量条数去判断有没有结果）。
  Future<int> countFiltered({
    OperationAction? action,
    OperationTarget? targetType,
    int? sinceMs,
  }) async {
    final List<String> clauses = <String>[];
    final List<Object?> args = <Object?>[];
    if (action != null) {
      clauses.add('action = ?');
      args.add(action.value);
    }
    if (targetType != null) {
      clauses.add('target_type = ?');
      args.add(targetType.value);
    }
    if (sinceMs != null) {
      clauses.add('created_at >= ?');
      args.add(sinceMs);
    }
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM operation_logs'
      '${clauses.isEmpty ? '' : ' WHERE ' + clauses.join(' AND ')}',
      args.isEmpty ? null : args,
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM operation_logs');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 只保留最近 keep 条。
  ///
  /// 日志是「最近发生了什么」的答案，不是审计档案。不设上限的话，
  /// 一个每天记 10 笔账的人两年后会有 7000 条，日志页首屏查询开始变慢，
  /// 而其中 99% 早就不看了。默认留 2000 条，够翻半年。
  Future<int> prune({int keep = kLogArchiveLimit}) async {
    if (keep <= 0) return clear();
    // 取「第 keep 条」的时间当 cutoff（OFFSET keep-1），再删严格更早的，
    // 这样删完正好剩 keep 条。
    // 用 < 而不是 <=：同一毫秒可能写了多条，<= 会把它们一起删掉，
    // 剩下不到 keep 条。
    final rows = await _db.rawQuery(
      'SELECT created_at FROM operation_logs ORDER BY created_at DESC '
      'LIMIT 1 OFFSET ?',
      <Object?>[keep - 1],
    );
    if (rows.isEmpty) return 0;
    final int cutoff = (rows.first['created_at'] as num).toInt();
    return _db.delete(
      'operation_logs',
      where: 'created_at < ?',
      whereArgs: <Object?>[cutoff],
    );
  }

  Future<int> clear() => _db.delete('operation_logs');
}
