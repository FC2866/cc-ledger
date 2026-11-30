import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 一条日志记的是哪一类写操作。
///
/// 【为什么是枚举而不是自由字符串】
/// 日志页要按类别筛，自由字符串三个月后必然出现 'delete' / 'deleted' /
/// 'Delete' 三种写法，筛出来的条数对不上，用户会以为日志丢了。
/// 枚举的 [value] 是落库值，加新值只能往后追加，不能改名 ——
/// 改名等于让历史日志变成「未知操作」。
enum OperationAction {
  create('create', '新增'),
  update('update', '修改'),
  delete('delete', '删除'),
  batchUpdate('batch_update', '批量修改'),
  batchDelete('batch_delete', '批量删除'),
  reconcile('reconcile', '手动平账'),
  budgetSet('budget_set', '预算变更'),
  restore('restore', '快照回滚'),
  accountEdit('account_edit', '账户变更'),

  /// CSV 导入（V12 批 3）。
  ///
  /// 【为什么不是「批量新增」】批量新增说的是「用户勾了几笔然后一起改」，
  /// 导入说的是「一个文件变成了账」。翻日志的人需要能一眼分出「这批账是
  /// 从外面搬进来的」和「是我自己一笔笔记的」—— 前者可疑，后者可信。
  import('import', '数据导入'),

  /// 载入示例账本（V14 / P2-3）。
  ///
  /// 【为什么单独一条而不是复用 import】导入是「外面搬进来的一份真账」，
  /// 示例是「我点了一下看看长什么样」。翻日志的人需要能一眼分出这两种，
  /// 而且示例是可以整批撤掉的 —— 复用 import 会让撤销时误删真导入。
  sampleLoad('sample_load', '载入示例'),

  /// 移除示例账本。破坏性动作，界面用暖色标注。
  sampleClear('sample_clear', '移除示例');

  const OperationAction(this.value, this.label);

  final String value;
  final String label;

  /// 未知值落成 [update] 而不是抛异常：降级回装的用户带着新版本写下的
  /// 日志进来，为了一个标签把日志页打挂不值得。
  static OperationAction fromValue(String? value) {
    return OperationAction.values.firstWhere(
      (OperationAction a) => a.value == value,
      orElse: () => OperationAction.update,
    );
  }

  /// 删除类操作在界面上用暖色标注（不可逆的那几种）。
  bool get isDestructive =>
      this == OperationAction.delete ||
      this == OperationAction.batchDelete ||
      this == OperationAction.restore ||
      this == OperationAction.sampleClear;
}

/// 日志指向的对象类别。只用于展示与将来的「跳过去看看」。
enum OperationTarget {
  transaction('transaction', '流水'),
  account('account', '账户'),
  budget('budget', '预算'),
  snapshot('snapshot', '快照'),
  category('category', '分类'),
  project('project', '项目'),
  tag('tag', '标签');

  const OperationTarget(this.value, this.label);

  final String value;
  final String label;

  static OperationTarget fromValue(String? value) {
    return OperationTarget.values.firstWhere(
      (OperationTarget t) => t.value == value,
      orElse: () => OperationTarget.transaction,
    );
  }
}

/// 本地操作日志。对应 DDL 表 operation_logs（v7）。
///
/// 【设计取舍：为什么存 summary 文本】
/// 日志是给人看的。事后翻账的人要的是「删掉了 ￥35.00 的餐饮支出」，
/// 而不是 {"amount":3500,"type":"expense"}。所以 summary 在**写入那一刻**
/// 就渲染成完整中文（金额走 Money.formatCents，永远两位小数），
/// 读的时候不需要再查分类表/账户表 —— 那些对象可能已经被删了。
///
/// [detail] 才是机器可读的 JSON（旧值、新值、id 列表），供将来做撤销用。
/// 它可能很大，所以日志页默认不解析它。
@immutable
class OperationLogModel {
  const OperationLogModel({
    required this.id,
    required this.action,
    required this.targetType,
    this.targetId,
    required this.summary,
    this.detail,
    this.amountCents = 0,
    required this.createdAt,
  });

  final String id;
  final OperationAction action;
  final OperationTarget targetType;

  /// 目标对象 id。批量操作时为 null（一次动 N 笔，指向不了单个）。
  final String? targetId;

  /// 一句话说明，写入时已渲染成完整中文。
  final String summary;

  /// 机器可读的附加信息（JSON 字符串），可能为 null。
  final String? detail;

  /// 涉及金额，单位分。0 表示这笔操作不涉及金额（如改分类）。
  final int amountCents;
  final int createdAt;

  factory OperationLogModel.create({
    required OperationAction action,
    required OperationTarget targetType,
    String? targetId,
    required String summary,
    String? detail,
    int amountCents = 0,
    int? nowMs,
    String? id,
  }) {
    return OperationLogModel(
      id: id ?? _uuid.v4(),
      action: action,
      targetType: targetType,
      targetId: targetId,
      summary: summary,
      detail: detail,
      amountCents: amountCents,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory OperationLogModel.fromMap(Map<String, Object?> map) {
    return OperationLogModel(
      id: map['id']! as String,
      action: OperationAction.fromValue(map['action'] as String?),
      targetType: OperationTarget.fromValue(map['target_type'] as String?),
      targetId: map['target_id'] as String?,
      summary: (map['summary'] as String?) ?? '',
      detail: map['detail'] as String?,
      amountCents: (map['amount_cents'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num).toInt(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'action': action.value,
      'target_type': targetType.value,
      'target_id': targetId,
      'summary': summary,
      'detail': detail,
      'amount_cents': amountCents,
      'created_at': createdAt,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is OperationLogModel && other.id == id);

  @override
  int get hashCode => id.hashCode;
}
