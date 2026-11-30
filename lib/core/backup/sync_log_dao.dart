import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// 一次同步/备份的结果状态。
///
/// 只落两种值：成功与失败。故意不做「部分成功」——一份备份要么完整躺在
/// 云端（能用来恢复），要么不能。中间态写进日志只会让下次排查时误判。
class SyncLogStatus {
  const SyncLogStatus._();

  static const String success = 'success';
  static const String failure = 'failure';

  static const List<String> all = <String>[success, failure];

  static bool isValid(String value) => all.contains(value);
}

/// sync_logs 表里的一行（指令 14 引入写入方，表结构在指令 01 就建好了）。
class SyncLogEntry {
  const SyncLogEntry({
    required this.id,
    required this.syncTime,
    required this.status,
    required this.fileName,
    this.errorMessage,
  });

  final String id;

  /// 毫秒时间戳。
  final int syncTime;

  /// [SyncLogStatus] 之一。
  final String status;

  /// 涉及的文件名；失败且还没确定文件名时是空串。
  final String fileName;

  /// 失败原因（已翻译成中文）；成功时为 null。
  final String? errorMessage;

  bool get isSuccess => status == SyncLogStatus.success;

  DateTime get syncDateTime => DateTime.fromMillisecondsSinceEpoch(syncTime);

  Map<String, Object?> toRow() => <String, Object?>{
        'id': id,
        'sync_time': syncTime,
        'status': status,
        'file_name': fileName,
        'error_message': errorMessage,
      };

  static SyncLogEntry fromRow(Map<String, Object?> row) {
    return SyncLogEntry(
      id: row['id']! as String,
      syncTime: (row['sync_time']! as num).toInt(),
      status: row['status']! as String,
      fileName: (row['file_name'] as String?) ?? '',
      errorMessage: row['error_message'] as String?,
    );
  }

  @override
  String toString() =>
      'SyncLogEntry($status, $fileName, $syncDateTime, $errorMessage)';
}

/// 同步日志读写（指令 14）。
///
/// 写入**永不抛异常**：日志是审计信息，不是业务前提。一次备份成功了却因为
/// 「日志写不进去」让用户看到失败弹窗，是本末倒置。
class SyncLogDao {
  SyncLogDao(
      {required Database database, Uuid? uuid, DateTime Function()? clock})
      : _db = database,
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final Database _db;
  final Uuid _uuid;
  final DateTime Function() _clock;

  /// 默认保留多少条历史（指令 15）。
  ///
  /// 100 条足够回答「最近两周到底同步了什么」；再多就是给一个没人翻的
  /// 审计表做无限增长。自动备份每 5 分钟最多写一条，100 条约等于两天的
  /// 连续使用记录，配合下面的 [prune] 形成硬上限。
  static const int defaultKeepCount = 100;

  /// 写入一条日志；失败时返回 null（不抛）。
  ///
  /// 写入成功后顺手做一次保留策略清理（指令 15）：日志表不该无限长大，
  /// 而清理失败同样不能影响「这次备份成功了」这个事实，所以吞掉异常。
  Future<String?> append({
    required String status,
    required String fileName,
    String? errorMessage,
    int? syncTime,
    String? id,
  }) async {
    if (!SyncLogStatus.isValid(status)) {
      throw ArgumentError.value(status, 'status', '未知的同步状态');
    }
    final String logId = id ?? _uuid.v4();
    try {
      await _db.insert('sync_logs', <String, Object?>{
        'id': logId,
        'sync_time': syncTime ?? _clock().millisecondsSinceEpoch,
        'status': status,
        'file_name': fileName,
        'error_message': errorMessage,
      });
    } catch (_) {
      return null;
    }
    // 清理放在写入之后、返回值之前：调用方拿到 id 时表里已经收敛到上限，
    // 不会出现「刚写完就被下一次查询发现超量」的中间态。
    await prune();
    return logId;
  }

  /// 只保留最新的 [keep] 条，返回被删掉的条数。
  ///
  /// 按 `sync_time` 升序删除最旧的记录：时间戳相同的两条（同一毫秒内的
  /// 连续失败）用 `id` 兜底排序，保证删除集合是确定的、可被测试断言。
  /// [keep] < 1 时抛 [ArgumentError]：允许传 0 就等于允许把审计表清空，
  /// 那是 [clear] 的职责，不该由一个「清理」方法顺手完成。
  Future<int> prune({int keep = defaultKeepCount}) async {
    if (keep < 1) {
      throw ArgumentError.value(keep, 'keep', '至少保留 1 条日志');
    }
    try {
      final List<Map<String, Object?>> rows = await _db.query(
        'sync_logs',
        columns: <String>['id'],
        orderBy: 'sync_time ASC, id ASC',
      );
      final int excess = rows.length - keep;
      if (excess <= 0) return 0;
      final List<String> staleIds = rows
          .take(excess)
          .map((Map<String, Object?> row) => row['id']! as String)
          .toList(growable: false);
      // 分批删除：SQLite 的变量上限是 999，一次塞 500 个 id 既够快也不会越界。
      int deleted = 0;
      for (int start = 0; start < staleIds.length; start += 500) {
        final List<String> chunk = staleIds.sublist(
          start,
          (start + 500).clamp(0, staleIds.length),
        );
        final String placeholders =
            List<String>.filled(chunk.length, '?').join(', ');
        deleted += await _db.delete(
          'sync_logs',
          where: 'id IN ($placeholders)',
          whereArgs: chunk,
        );
      }
      return deleted;
    } catch (_) {
      // 清理失败不改变「日志写进去了」这个结果。
      return 0;
    }
  }

  /// 最近若干条（新的在前）。
  Future<List<SyncLogEntry>> recent({int limit = 20}) async {
    final List<Map<String, Object?>> rows = await _db.query(
      'sync_logs',
      orderBy: 'sync_time DESC',
      limit: limit,
    );
    return rows.map(SyncLogEntry.fromRow).toList(growable: false);
  }

  /// 清空（「重置全部数据」时用）。
  Future<void> clear() async {
    await _db.delete('sync_logs');
  }
}
