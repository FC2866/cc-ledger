import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';
import 'transaction_model.dart';

const _uuid = Uuid();

/// 快捷记账模板（指令 22）。对应 DDL 表 templates。
///
/// 模板存在的理由只有一个：**同一个动作每周要重复三遍以上**。
/// 「进货材料 + 现金 + 市集摆摊 + ￥320」这种组合，手动选五次不如点一下。
///
/// [amountCents] 为 0 表示「只预填其余字段，金额留空」：
/// 摆摊每天金额不同，预填一个数字反而要用户每次先删掉。
class TemplateModel {
  const TemplateModel({
    required this.id,
    required this.name,
    required this.type,
    this.amountCents = 0,
    this.categoryId,
    this.accountId,
    this.targetAccountId,
    this.projectId,
    this.note,
    this.sortOrder = 0,
    this.useCount = 0,
    required this.createdAt,
  });

  final String id;

  /// 模板名（按钮上显示的短标签，如「进货」「收摊结账」）。
  final String name;
  final TransactionType type;

  /// 预填金额，单位：分。0 = 不预填。
  final int amountCents;
  final String? categoryId;
  final String? accountId;
  final String? targetAccountId;
  final String? projectId;
  final String? note;

  /// 排序权重，小的在前。
  final int sortOrder;

  /// 被使用次数。排序时 use_count 高的优先，最常用的自然浮上来。
  final int useCount;
  final int createdAt;

  bool get hasAmount => amountCents > 0;

  double get amount => Money.toYuan(amountCents);

  String get amountText => Money.formatCents(amountCents);

  factory TemplateModel.create({
    required String name,
    required TransactionType type,
    double amount = 0,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    String? note,
    int sortOrder = 0,
    String? id,
    int? nowMs,
  }) {
    return TemplateModel(
      id: id ?? _uuid.v4(),
      name: name,
      type: type,
      amountCents: Money.fromYuan(amount),
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note,
      sortOrder: sortOrder,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory TemplateModel.fromMap(Map<String, Object?> map) {
    return TemplateModel(
      id: map['id']! as String,
      name: map['name']! as String,
      type: TransactionType.fromValue(map['type']! as String),
      amountCents: (map['amount'] as num?)?.toInt() ?? 0,
      categoryId: map['category_id'] as String?,
      accountId: map['account_id'] as String?,
      targetAccountId: map['target_account_id'] as String?,
      projectId: map['project_id'] as String?,
      note: map['note'] as String?,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      useCount: (map['use_count'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num).toInt(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'type': type.value,
      'amount': amountCents,
      'category_id': categoryId,
      'account_id': accountId,
      'target_account_id': targetAccountId,
      'project_id': projectId,
      'note': note,
      'sort_order': sortOrder,
      'use_count': useCount,
      'created_at': createdAt,
    };
  }

  TemplateModel copyWith({
    String? name,
    TransactionType? type,
    int? amountCents,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    String? note,
    int? sortOrder,
    int? useCount,
  }) {
    return TemplateModel(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      amountCents: amountCents ?? this.amountCents,
      categoryId: categoryId ?? this.categoryId,
      accountId: accountId ?? this.accountId,
      targetAccountId: targetAccountId ?? this.targetAccountId,
      projectId: projectId ?? this.projectId,
      note: note ?? this.note,
      sortOrder: sortOrder ?? this.sortOrder,
      useCount: useCount ?? this.useCount,
      createdAt: createdAt,
    );
  }

  /// 用模板直接生成一笔待保存的流水。
  ///
  /// 模板只是「帮用户填表」，落库的仍是一笔人手记的账，
  /// 所以 sourceType 固定 manual，不冒充系统调账。
  TransactionModel toTransaction({int? nowMs, DateTime? date}) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final DateTime when = date ?? DateTime.now();
    return TransactionModel.createFromCents(
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note,
      date: when.millisecondsSinceEpoch,
      sourceType: TransactionSource.manual,
      nowMs: stamp,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TemplateModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'TemplateModel(id: $id, name: $name, type: ${type.value}, amount: $amountText)';
}
