import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';

const _uuid = Uuid();

/// 交易类型。对应 DDL 的 CHECK(type IN ('expense','income','transfer'))。
enum TransactionType {
  expense('expense'),
  income('income'),
  transfer('transfer');

  const TransactionType(this.value);

  final String value;

  static TransactionType fromValue(String value) {
    return TransactionType.values.firstWhere(
      (t) => t.value == value,
      orElse: () => throw ArgumentError('未知交易类型: $value'),
    );
  }
}

/// 交易来源类型。MVP 阶段恒为 manual，为后续 AI 识别预留。
///
/// [systemAdjustment] 是「手动平账」生成的系统流水：用户对账后发现
/// 账户余额和现实不符，系统按差额补一笔收入/支出，让余额回到真实值。
/// 它和 manual 的区别只有来源标记，但这一位很关键 —— 事后翻账时
/// 能一眼看出「这笔不是花掉的，是对账对出来的」。
enum TransactionSource {
  manual('manual'),
  aiOcr('ai_ocr'),
  aiVoice('ai_voice'),
  systemAdjustment('system_adjustment'),

  /// 示例账本（V14 / P2-3）。
  ///
  /// 【为什么要单独一档而不是复用 manual】示例数据必须能被「一键移除」
  /// 精确找回：复用 manual 就只能靠 note 前缀或时间窗去猜，猜错就是删了
  /// 用户自己的账。给它一个自己的来源值，移除时一条 WHERE 就够。
  /// 导出 CSV 时也据此标成「示例」，免得把演示数据当成自己的账。
  sample('sample'),

  /// 自动捕获（V35）：无障碍服务读到前台支付页文案后自动生成的草稿。
  ///
  /// 【为什么不复用 aiOcr / aiVoice】那些是「用户主动发起的一次识别」，
  /// 这笔是「系统在旁边看到了」。事后翻账时用户要能一眼分辨
  /// 「我记的」和「它替我记的」—— 两者被追责的人不一样。
  /// 【为什么不是 manual】自动捕获的备注是支付 App 的原文，可能含商户名，
  /// 和用户手写的那句备注不是一回事，混在一起会污染搜索。
  autoCapture('auto_capture');

  const TransactionSource(this.value);

  final String value;

  static TransactionSource fromValue(String value) {
    return TransactionSource.values.firstWhere(
      (t) => t.value == value,
      orElse: () => TransactionSource.manual,
    );
  }
}

/// 交易明细。对应 DDL 表 transactions。
///
/// 语义约定（主文档未写明，此处定死，DAO 必须遵守）：
/// - [amountCents] 恒为正数，方向由 [type] 决定。存分，DB 列是 INTEGER。
/// - [type] == transfer 时，[accountId] 为转出账户，[targetAccountId] 为转入账户；
///   转账不计入收入/支出汇总，只影响账户余额。
/// - [projectId] 为空表示「个人日常」，非空表示归属某个专项项目（对应主文档 4.2 模式 A/C）。
/// - [tags] 在 DB 中以 JSON 数组字符串存储，模型层用 List 暴露。
class TransactionModel {
  const TransactionModel({
    required this.id,
    required this.amountCents,
    required this.type,
    this.categoryId,
    this.accountId,
    this.targetAccountId,
    this.projectId,
    required this.date,
    this.note,
    this.sourceType = TransactionSource.manual,
    this.rawInput,
    this.tags = const <String>[],
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;

  /// 金额，单位：分，恒为正。
  final int amountCents;
  final TransactionType type;
  final String? categoryId;
  final String? accountId;
  final String? targetAccountId;
  final String? projectId;

  /// 交易发生时间，毫秒时间戳。
  final int date;
  final String? note;
  final TransactionSource sourceType;
  final String? rawInput;
  final List<String> tags;
  final int createdAt;
  final int updatedAt;

  /// 金额，单位：元。展示用。
  double get amount => Money.toYuan(amountCents);

  String get amountText => Money.formatCents(amountCents);

  /// 是否归属专项项目（非个人日常）。
  bool get belongsToProject => projectId != null;

  /// 是否为转账（不计入收支统计）。
  bool get isTransfer => type == TransactionType.transfer;

  /// 记入汇总的带符号金额：收入为正，支出为负，转账为 0。
  ///
  /// 所有统计都走这个 getter，避免每处重写一遍三元判断。
  int get signedAmountCents => switch (type) {
        TransactionType.income => amountCents,
        TransactionType.expense => -amountCents,
        TransactionType.transfer => 0,
      };

  /// 用「元」入参构造（UI 输入框、AI 解析结果都是元）。
  factory TransactionModel.create({
    required double amount,
    required TransactionType type,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    int? date,
    String? note,
    TransactionSource sourceType = TransactionSource.manual,
    String? rawInput,
    List<String> tags = const <String>[],
    String? id,
    int? nowMs,
  }) {
    return TransactionModel.createFromCents(
      amountCents: Money.fromYuan(amount),
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      date: date,
      note: note,
      sourceType: sourceType,
      rawInput: rawInput,
      tags: tags,
      id: id,
      nowMs: nowMs,
    );
  }

  /// 用「分」入参构造（DAO / 测试 / 从 DB 回读的路径）。
  factory TransactionModel.createFromCents({
    required int amountCents,
    required TransactionType type,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    int? date,
    String? note,
    TransactionSource sourceType = TransactionSource.manual,
    String? rawInput,
    List<String> tags = const <String>[],
    String? id,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return TransactionModel(
      id: id ?? _uuid.v4(),
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      date: date ?? now,
      note: note,
      sourceType: sourceType,
      rawInput: rawInput,
      tags: tags,
      createdAt: now,
      updatedAt: now,
    );
  }

  factory TransactionModel.fromMap(Map<String, Object?> map) {
    return TransactionModel(
      id: map['id']! as String,
      amountCents: (map['amount'] as num).toInt(),
      type: TransactionType.fromValue(map['type']! as String),
      categoryId: map['category_id'] as String?,
      accountId: map['account_id'] as String?,
      targetAccountId: map['target_account_id'] as String?,
      projectId: map['project_id'] as String?,
      date: (map['date'] as num).toInt(),
      note: map['note'] as String?,
      sourceType: TransactionSource.fromValue(
        (map['source_type'] as String?) ?? TransactionSource.manual.value,
      ),
      rawInput: map['raw_input'] as String?,
      tags: _decodeTags(map['tags'] as String?),
      createdAt: (map['created_at'] as num).toInt(),
      updatedAt: (map['updated_at'] as num).toInt(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'amount': amountCents,
      'type': type.value,
      'category_id': categoryId,
      'account_id': accountId,
      'target_account_id': targetAccountId,
      'project_id': projectId,
      'date': date,
      'note': note,
      'source_type': sourceType.value,
      'raw_input': rawInput,
      'tags': _encodeTags(tags),
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  TransactionModel copyWith({
    int? amountCents,
    TransactionType? type,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    int? date,
    String? note,
    TransactionSource? sourceType,
    String? rawInput,
    List<String>? tags,
    int? updatedAt,
  }) {
    return TransactionModel(
      id: id,
      amountCents: amountCents ?? this.amountCents,
      type: type ?? this.type,
      categoryId: categoryId ?? this.categoryId,
      accountId: accountId ?? this.accountId,
      targetAccountId: targetAccountId ?? this.targetAccountId,
      projectId: projectId ?? this.projectId,
      date: date ?? this.date,
      note: note ?? this.note,
      sourceType: sourceType ?? this.sourceType,
      rawInput: rawInput ?? this.rawInput,
      tags: tags ?? this.tags,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 把标签列表编码成入库用的字符串（空列表返回 null）。
  ///
  /// 【为什么是公开的】标签管理页要批量改写一整批流水的 tags，
  /// 走的是「读出来 → 改 → 写回」而不是 SQL 字符串替换：标签里可能有
  /// 引号、逗号、反斜杠，SQL 侧的 REPLACE 会把 `["a,b"]` 拆成两段。
  /// 那个路径必须和 [fromMap] / [toMap] 用同一份编解码，否则写回去的
  /// 字符串下一次就读不出来了。
  static String? encodeTags(List<String> tags) => _encodeTags(tags);

  /// 把入库字符串解回标签列表。与 [fromMap] 共用同一份实现。
  static List<String> decodeTags(String? raw) => _decodeTags(raw);

  /// 手写 JSON 数组编解码：tags 只有扁平字符串数组，不值得引 dart:convert。
  static String? _encodeTags(List<String> tags) {
    if (tags.isEmpty) return null;
    final escaped = tags.map(_escape).join('","');
    return '["$escaped"]';
  }

  static List<String> _decodeTags(String? raw) {
    if (raw == null || raw.isEmpty || raw == '[]') return const <String>[];
    var body = raw.trim();
    if (body.startsWith('[')) body = body.substring(1);
    if (body.endsWith(']')) body = body.substring(0, body.length - 1);
    if (body.isEmpty) return const <String>[];

    final result = <String>[];
    final buffer = StringBuffer();
    var escaped = false;
    var inQuote = false;
    for (var i = 0; i < body.length; i++) {
      final ch = body[i];
      if (escaped) {
        buffer.write(ch);
        escaped = false;
        continue;
      }
      if (ch == r'\') {
        escaped = true;
        continue;
      }
      if (ch == '"') {
        inQuote = !inQuote;
        continue;
      }
      if (ch == ',' && !inQuote) {
        result.add(buffer.toString());
        buffer.clear();
        continue;
      }
      buffer.write(ch);
    }
    result.add(buffer.toString());
    return List<String>.unmodifiable(result.where((e) => e.isNotEmpty));
  }

  static String _escape(String value) {
    final buffer = StringBuffer();
    for (final rune in value.runes) {
      final ch = String.fromCharCode(rune);
      switch (ch) {
        case '"':
          buffer.write(r'\"');
        case r'\':
          buffer.write(r'\\');
        case '\n':
          buffer.write(r'\n');
        case '\r':
          buffer.write(r'\r');
        case '\t':
          buffer.write(r'\t');
        default:
          buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TransactionModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'TransactionModel(id: $id, type: ${type.value}, amount: $amountText, project: $projectId)';
}
