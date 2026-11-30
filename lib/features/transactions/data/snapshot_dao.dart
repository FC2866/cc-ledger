import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/backup/backup_data_engine.dart';
import '../../../core/database/app_database.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import 'models/snapshot_model.dart';

const _uuid = Uuid();

/// 本地快照读写（指令 22）。
///
/// 快照内容直接复用 [BackupDataEngine.exportToJson] 的输出 ——
/// 回滚 = 导入一份快照，不需要第二套恢复逻辑，
/// 也就不会出现「备份能恢复、快照恢复不了」这种两套代码各自跑偏的事。
class SnapshotDao {
  SnapshotDao({Database? database, BackupDataEngine? engine})
      : _injected = database,
        _engineInjected = engine;

  final Database? _injected;
  final BackupDataEngine? _engineInjected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  BackupDataEngine get _engine =>
      _engineInjected ?? BackupDataEngine(database: _db);

  /// 最多保留多少个快照。
  ///
  /// 12 是权衡：一天手动 + 自动加起来大约 3~5 个，12 个能覆盖最近两三天，
  /// 再多就得开始担心手机存储（每份几百 KB）。
  static const int maxSnapshots = 12;

  /// 生成一份快照并落库。
  ///
  /// [label] 为空时按 [reason] 自动起名，避免列表里出现一堆「未命名」。
  Future<SnapshotModel> create({
    required String reason,
    String? label,
    int? nowMs,
  }) async {
    final ExportPayload payload = await _engine.exportToJson(pretty: false);
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final Map<String, Object?> root =
        jsonDecode(payload.json) as Map<String, Object?>;
    final Map<String, Object?> data =
        (root['data'] as Map<String, Object?>?) ?? <String, Object?>{};

    int countOf(String table) {
      final Object? rows = data[table];
      return rows is List<Object?> ? rows.length : 0;
    }

    final SnapshotModel snapshot = SnapshotModel(
      id: _uuid.v4(),
      label: (label == null || label.trim().isEmpty)
          ? _autoLabel(reason, stamp)
          : label.trim(),
      reason: reason,
      payload: payload.json,
      accountCount: countOf('accounts'),
      categoryCount: countOf('categories'),
      projectCount: countOf('projects'),
      transactionCount: countOf('transactions'),
      sizeBytes: utf8.encode(payload.json).length,
      createdAt: stamp,
    );

    await _db.insert('snapshots', snapshot.toMap());
    await prune();
    return snapshot;
  }

  static String _autoLabel(String reason, int stampMs) {
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(stampMs);
    final String hh = t.hour.toString().padLeft(2, '0');
    final String mm = t.minute.toString().padLeft(2, '0');
    final String mmdd = t.month.toString().padLeft(2, '0') +
        '-' +
        t.day.toString().padLeft(2, '0');
    final String prefix = snapshotReasonLabel(reason);
    return prefix + ' · ' + mmdd + ' ' + hh + ':' + mm;
  }

  /// 列表：新的在前，不带 payload。
  Future<List<SnapshotModel>> list({int limit = 50}) async {
    final rows = await _db.query(
      'snapshots',
      columns: SnapshotModel.lightColumns,
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(SnapshotModel.fromMap).toList(growable: false);
  }

  /// 取完整快照（含 payload），回滚时用。
  Future<SnapshotModel?> getById(String id) async {
    final rows = await _db.query(
      'snapshots',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SnapshotModel.fromMap(rows.first);
  }

  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM snapshots');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<void> delete(String id) async {
    await _db.delete('snapshots', where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<void> clear() async {
    await _db.delete('snapshots');
  }

  /// 只保留最近 [maxSnapshots] 个，超出的按时间从旧到新删。
  ///
  /// 返回删掉的个数（测试要断言「没有无限膨胀」）。
  Future<int> prune() async {
    final List<Map<String, Object?>> rows = await _db.query(
      'snapshots',
      columns: <String>['id'],
      orderBy: 'created_at DESC',
      offset: maxSnapshots,
    );
    if (rows.isEmpty) return 0;
    final List<String> stale =
        rows.map((Map<String, Object?> r) => r['id']! as String).toList();
    await _db.delete(
      'snapshots',
      where:
          'id IN (' + List<String>.filled(stale.length, '?').join(', ') + ')',
      whereArgs: stale,
    );
    return stale.length;
  }

  /// 把某个快照写回数据库。
  ///
  /// **回滚前会自动再存一份当前状态的快照**：
  /// 用户点了「回到三天前」，结果发现那份快照里少了两笔刚记的账 ——
  /// 没有这一步他就永久失去了那两笔。多存一份的代价是几百 KB。
  Future<ImportSummary> restore(String id) async {
    final SnapshotModel? snapshot = await getById(id);
    if (snapshot == null) {
      throw StateError('快照不存在或已被清理：' + id);
    }
    await create(reason: kSnapshotReasonBeforeRollback, label: '回滚前自动存档');
    final ImportSummary summary =
        await _engine.importFromJson(snapshot.payload, clearExisting: true);
    // 日志在导入**之后**写：导入会 clearExisting 清掉 tableOrder 里的
    // 九张业务表，但 operation_logs 与 snapshots 都不在备份表清单里，
    // 所以不会被清掉 —— 这正是想要的行为：回滚抹掉账目，但
    // 「谁在什么时候回滚过」必须留着。
    await OperationLogDao(database: _db).write(
      OperationLogModel.create(
        action: OperationAction.restore,
        targetType: OperationTarget.snapshot,
        targetId: snapshot.id,
        summary: OperationLogText.restored(snapshot.label, summary.total),
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'snapshot_id': snapshot.id,
          'snapshot_label': snapshot.label,
          'record_count': summary.total,
        }),
      ),
    );
    return summary;
  }
}
