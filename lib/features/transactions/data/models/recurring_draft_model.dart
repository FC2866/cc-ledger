import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';
import 'recurring_plan_model.dart';
import 'transaction_model.dart';

const _uuid = Uuid();

/// 草稿状态。对应 DDL 的 CHECK(status IN ('pending','ignored'))。
///
/// 只有两态，没有「已确认」：确认之后草稿会被删掉，
/// 真相落在 transactions 里。留一份 confirmed 副本迟早会跟真实流水对不上。
enum DraftStatus {
  pending('pending'),
  ignored('ignored');

  const DraftStatus(this.value);

  final String value;

  static DraftStatus fromValue(String? value) {
    return DraftStatus.values.firstWhere(
      (DraftStatus s) => s.value == value,
      orElse: () => DraftStatus.pending,
    );
  }
}

/// 周期账单的待确认草稿（指令 23 二②）。对应 DDL 表 recurring_drafts。
///
/// 为什么不直接把到期的计划当草稿：计划是**规则**（每周三 ￥35），
/// 草稿是**某一期具体要记的那笔钱**。混在一起的话，用户改一次规则
/// 就会改写掉历史上所有还没确认的期次，而且「这期我不用记」没地方存。
///
/// [amountCents] 恒为正数（方向由 [type] 决定），与 transactions 一致 ——
/// 确认时原样拷过去，两边类型不一致就等于在写库前埋一个隐式转换。
class RecurringDraftModel {
  const RecurringDraftModel({
    required this.id,
    this.planId,
    required this.name,
    required this.type,
    required this.amountCents,
    this.categoryId,
    this.accountId,
    this.targetAccountId,
    this.projectId,
    this.note,
    required this.dueAt,
    this.status = DraftStatus.pending,
    required this.createdAt,
  });

  final String id;

  /// 来源计划。手动生成的草稿（暂时没有入口）为 null。
  final String? planId;
  final String name;
  final TransactionType type;

  /// 金额，单位：分，恒为正数。
  final int amountCents;
  final String? categoryId;
  final String? accountId;
  final String? targetAccountId;
  final String? projectId;
  final String? note;

  /// 这一期的到期时刻（毫秒时间戳）。用计划算出的 due，不是创建时刻。
  final int dueAt;
  final DraftStatus status;
  final int createdAt;

  bool get isPending => status == DraftStatus.pending;

  /// 展示用金额（元）。与 TemplateModel 同构。
  double get amount => Money.toYuan(amountCents);
  String get amountText => Money.formatCents(amountCents);

  /// 从计划生成某一期的草稿。
  ///
  /// 金额取计划的金额、其余字段整组拷过来 —— 用户确认时看到的就是
  /// 计划里配的那一套，而不是一个空壳。
  factory RecurringDraftModel.fromPlan(
    RecurringPlanModel plan, {
    int? dueAt,
    int? nowMs,
    String? id,
  }) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return RecurringDraftModel(
      id: id ?? _uuid.v4(),
      planId: plan.id,
      name: plan.name,
      type: plan.type,
      amountCents: plan.amountCents,
      categoryId: plan.categoryId,
      accountId: plan.accountId,
      targetAccountId: plan.targetAccountId,
      projectId: plan.projectId,
      note: plan.note,
      dueAt: dueAt ?? plan.nextDueAt,
      status: DraftStatus.pending,
      createdAt: stamp,
    );
  }

  /// 草稿转成一条待落库的流水。
  ///
  /// 日期用 [dueAt] 而不是「现在」：房租是 11 月 1 日该交的，
  /// 用户 3 号才点确认，这笔账仍然该落在 11 月 1 日，
  /// 否则月度汇总会把它算进下个月。
  TransactionModel toTransaction({int? nowMs}) {
    return TransactionModel.createFromCents(
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note,
      date: dueAt,
      nowMs: nowMs,
    );
  }

  RecurringDraftModel copyWith({
    String? name,
    TransactionType? type,
    int? amountCents,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    String? note,
    int? dueAt,
    DraftStatus? status,
  }) {
    return RecurringDraftModel(
      id: id,
      planId: planId,
      name: name ?? this.name,
      type: type ?? this.type,
      amountCents: amountCents ?? this.amountCents,
      categoryId: categoryId ?? this.categoryId,
      accountId: accountId ?? this.accountId,
      targetAccountId: targetAccountId ?? this.targetAccountId,
      projectId: projectId ?? this.projectId,
      note: note ?? this.note,
      dueAt: dueAt ?? this.dueAt,
      status: status ?? this.status,
      createdAt: createdAt,
    );
  }

  factory RecurringDraftModel.fromMap(Map<String, Object?> map) {
    return RecurringDraftModel(
      id: map['id'] as String,
      planId: map['plan_id'] as String?,
      name: map['name'] as String,
      type: TransactionType.fromValue(map['type'] as String),
      amountCents: (map['amount'] as num?)?.toInt() ?? 0,
      categoryId: map['category_id'] as String?,
      accountId: map['account_id'] as String?,
      targetAccountId: map['target_account_id'] as String?,
      projectId: map['project_id'] as String?,
      note: map['note'] as String?,
      dueAt: (map['due_at'] as num?)?.toInt() ?? 0,
      status: DraftStatus.fromValue(map['status'] as String?),
      createdAt: (map['created_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'plan_id': planId,
      'name': name,
      'type': type.value,
      'amount': amountCents,
      'category_id': categoryId,
      'account_id': accountId,
      'target_account_id': targetAccountId,
      'project_id': projectId,
      'note': note,
      'due_at': dueAt,
      'status': status.value,
      'created_at': createdAt,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RecurringDraftModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'RecurringDraftModel(id: ' + id + ', name: ' + name + ')';
}
