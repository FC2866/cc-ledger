/// 本地快照的元信息（指令 22）。对应 DDL 表 snapshots。
///
/// 快照与备份的区别：
/// - **备份**是给「换手机 / 重装」用的，用户主动导出到外部（文件 / 坚果云）。
/// - **快照**是给「我刚才批量删了 40 笔，想退回去」用的，自动或一键生成，留在本地。
///
/// 所以快照只保留最近若干个（见 SnapshotDao.prune），
/// 而备份可以留很多份 —— 两者共用同一份 JSON 结构（BackupDataEngine 的格式），
/// 这样回滚就是「导入一份备份」，不需要第二套恢复代码。
class SnapshotModel {
  const SnapshotModel({
    required this.id,
    required this.label,
    required this.reason,
    required this.payload,
    this.accountCount = 0,
    this.categoryCount = 0,
    this.projectCount = 0,
    this.transactionCount = 0,
    this.sizeBytes = 0,
    required this.createdAt,
  });

  final String id;

  /// 展示名，如「批量删除前」「回滚点 11-29 14:03」。
  final String label;

  /// 触发原因（机器可读）：manual / before_batch / before_import / before_rollback。
  final String reason;

  /// 整包 JSON，结构与备份完全一致。
  final String payload;

  final int accountCount;
  final int categoryCount;
  final int projectCount;
  final int transactionCount;

  /// payload 的字节数（UTF-8），列表页显示体积用。
  final int sizeBytes;
  final int createdAt;

  /// 快照里包含的记录总数。
  int get recordCount =>
      accountCount + categoryCount + projectCount + transactionCount;

  /// 体积的展示文案：小于 1 KB 显示字节，否则 KB 一位小数。
  String get sizeText {
    if (sizeBytes < 1024) return sizeBytes.toString() + ' B';
    final double kb = sizeBytes / 1024;
    return kb.toStringAsFixed(1) + ' KB';
  }

  /// 是否自动生成的（非用户手动点的那一下）。
  bool get isAutomatic => reason != kSnapshotReasonManual;

  factory SnapshotModel.fromMap(Map<String, Object?> map) {
    return SnapshotModel(
      id: map['id']! as String,
      label: map['label']! as String,
      reason: map['reason']! as String,
      // 列表查询走 lightColumns，根本没有 payload 这一列。
      // 这里用 '! ' 会在打开快照列表页时直接崩 —— 一个只读列表不该要求
      // 把每份几十 KB 的 JSON 都读进来才能渲染。
      payload: (map['payload'] as String?) ?? '',
      accountCount: (map['account_count'] as num?)?.toInt() ?? 0,
      categoryCount: (map['category_count'] as num?)?.toInt() ?? 0,
      projectCount: (map['project_count'] as num?)?.toInt() ?? 0,
      transactionCount: (map['transaction_count'] as num?)?.toInt() ?? 0,
      sizeBytes: (map['size_bytes'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num).toInt(),
    );
  }

  /// 列表页用的轻量视图：不带 payload，避免把几十 KB 的 JSON 全读进内存。
  static const List<String> lightColumns = <String>[
    'id',
    'label',
    'reason',
    'account_count',
    'category_count',
    'project_count',
    'transaction_count',
    'size_bytes',
    'created_at',
  ];

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'label': label,
      'reason': reason,
      'payload': payload,
      'account_count': accountCount,
      'category_count': categoryCount,
      'project_count': projectCount,
      'transaction_count': transactionCount,
      'size_bytes': sizeBytes,
      'created_at': createdAt,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is SnapshotModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'SnapshotModel(id: ' + id + ', label: ' + label + ')';
}

/// 手动创建。
const String kSnapshotReasonManual = 'manual';

/// 批量操作（删除 / 改归属 / 改账户）之前自动创建。
const String kSnapshotReasonBeforeBatch = 'before_batch';

/// 导入 / 恢复之前自动创建。
const String kSnapshotReasonBeforeImport = 'before_import';

/// 回滚之前自动创建（回滚本身也可能选错快照，得能再退回来）。
const String kSnapshotReasonBeforeRollback = 'before_rollback';

/// 原因的中文标签。
String snapshotReasonLabel(String reason) {
  switch (reason) {
    case kSnapshotReasonManual:
      return '手动';
    case kSnapshotReasonBeforeBatch:
      return '批量操作前';
    case kSnapshotReasonBeforeImport:
      return '导入前';
    case kSnapshotReasonBeforeRollback:
      return '回滚前';
    default:
      return reason;
  }
}
