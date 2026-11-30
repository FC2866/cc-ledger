import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';
import '../../domain/recurrence_schedule.dart';
import 'transaction_model.dart';

const _uuid = Uuid();

/// 周期账单计划（指令 22）。对应 DDL 表 recurring_plans。
///
/// 刻意**不做后台自动扣账**：记账工具擅自往账本里写钱，
/// 用户下次打开看到余额变了却不知道是谁改的，那是信任崩塌。
/// 到期只在首页提醒，用户点一下才真正入账（[toTransaction]）。
class RecurringPlanModel {
  const RecurringPlanModel({
    required this.id,
    required this.name,
    required this.type,
    required this.amountCents,
    this.categoryId,
    this.accountId,
    this.targetAccountId,
    this.projectId,
    this.note,
    required this.frequency,
    this.dayOfWeek,
    this.dayOfMonth,
    required this.nextDueAt,
    this.lastRunAt,
    this.isEnabled = true,
    required this.createdAt,
  });

  final String id;
  final String name;
  final TransactionType type;
  final int amountCents;
  final String? categoryId;
  final String? accountId;
  final String? targetAccountId;
  final String? projectId;
  final String? note;
  final RecurrenceFrequency frequency;

  /// 每周几（1..7），仅 weekly 有效。
  final int? dayOfWeek;

  /// 每月几号（1..31），仅 monthly 有效；遇到短月由 RecurrenceSchedule 钳位。
  final int? dayOfMonth;

  /// 下一次到期日（当天零点的毫秒时间戳）。
  final int nextDueAt;

  /// 上一次入账时间，从未入账为 null。
  final int? lastRunAt;
  final bool isEnabled;
  final int createdAt;

  double get amount => Money.toYuan(amountCents);

  String get amountText => Money.formatCents(amountCents);

  String get frequencyLabel => RecurrenceSchedule.describe(
        frequency: frequency,
        dayOfWeek: dayOfWeek,
        dayOfMonth: dayOfMonth,
      );

  bool isDueAt(int nowMs) =>
      isEnabled && RecurrenceSchedule.isDue(dueMs: nextDueAt, nowMs: nowMs);

  String dueLabelAt(int nowMs) =>
      RecurrenceSchedule.dueLabel(dueMs: nextDueAt, nowMs: nowMs);

  factory RecurringPlanModel.create({
    required String name,
    required TransactionType type,
    double amount = 0,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    String? note,
    required RecurrenceFrequency frequency,
    int? dayOfWeek,
    int? dayOfMonth,
    int? nowMs,
    String? id,
  }) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final int due = RecurrenceSchedule.firstDueOnOrAfter(
      fromMs: stamp,
      frequency: frequency,
      dayOfWeek: dayOfWeek,
      dayOfMonth: dayOfMonth,
    );
    return RecurringPlanModel(
      id: id ?? _uuid.v4(),
      name: name,
      type: type,
      amountCents: Money.fromYuan(amount),
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note,
      frequency: frequency,
      dayOfWeek:
          frequency == RecurrenceFrequency.weekly ? (dayOfWeek ?? 1) : null,
      dayOfMonth:
          frequency == RecurrenceFrequency.monthly ? (dayOfMonth ?? 1) : null,
      nextDueAt: due,
      isEnabled: true,
      createdAt: stamp,
    );
  }

  factory RecurringPlanModel.fromMap(Map<String, Object?> map) {
    return RecurringPlanModel(
      id: map['id']! as String,
      name: map['name']! as String,
      type: TransactionType.fromValue(map['type']! as String),
      amountCents: (map['amount'] as num).toInt(),
      categoryId: map['category_id'] as String?,
      accountId: map['account_id'] as String?,
      targetAccountId: map['target_account_id'] as String?,
      projectId: map['project_id'] as String?,
      note: map['note'] as String?,
      frequency: RecurrenceFrequency.fromValue(map['frequency'] as String?),
      dayOfWeek: (map['day_of_week'] as num?)?.toInt(),
      dayOfMonth: (map['day_of_month'] as num?)?.toInt(),
      nextDueAt: (map['next_due_at'] as num).toInt(),
      lastRunAt: (map['last_run_at'] as num?)?.toInt(),
      isEnabled: ((map['is_enabled'] as num?)?.toInt() ?? 1) == 1,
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
      'frequency': frequency.value,
      'day_of_week': dayOfWeek,
      'day_of_month': dayOfMonth,
      'next_due_at': nextDueAt,
      'last_run_at': lastRunAt,
      'is_enabled': isEnabled ? 1 : 0,
      'created_at': createdAt,
    };
  }

  RecurringPlanModel copyWith({
    String? name,
    TransactionType? type,
    int? amountCents,
    String? categoryId,
    String? accountId,
    String? targetAccountId,
    String? projectId,
    String? note,
    RecurrenceFrequency? frequency,
    int? dayOfWeek,
    int? dayOfMonth,
    int? nextDueAt,
    int? lastRunAt,
    bool? isEnabled,
  }) {
    return RecurringPlanModel(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      amountCents: amountCents ?? this.amountCents,
      categoryId: categoryId ?? this.categoryId,
      accountId: accountId ?? this.accountId,
      targetAccountId: targetAccountId ?? this.targetAccountId,
      projectId: projectId ?? this.projectId,
      note: note ?? this.note,
      frequency: frequency ?? this.frequency,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      dayOfMonth: dayOfMonth ?? this.dayOfMonth,
      nextDueAt: nextDueAt ?? this.nextDueAt,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      isEnabled: isEnabled ?? this.isEnabled,
      createdAt: createdAt,
    );
  }

  /// 入账后推进到下一次到期日。
  ///
  /// [runAtMs] 是实际入账时间；[catchUp] 为 true 时从**旧到期日**往后推一格，
  /// 为 false 时从「今天」重新对齐 —— 用户补记了三周前的账，
  /// 该继续按原来的日历节奏走，而不是把下次推到三周后的今天。
  RecurringPlanModel afterRun({required int runAtMs, bool catchUp = true}) {
    final int anchor =
        catchUp ? nextDueAt : RecurrenceSchedule.startOfDayMs(runAtMs);
    int next = RecurrenceSchedule.nextAfter(
      dueMs: anchor,
      frequency: frequency,
      dayOfWeek: dayOfWeek,
      dayOfMonth: dayOfMonth,
    );
    // 补记多期时不能停在过去的日期上，否则首页会一直挂着同一个提醒。
    final int today = RecurrenceSchedule.startOfDayMs(runAtMs);
    while (next <= today) {
      next = RecurrenceSchedule.nextAfter(
        dueMs: next,
        frequency: frequency,
        dayOfWeek: dayOfWeek,
        dayOfMonth: dayOfMonth,
      );
    }
    return copyWith(nextDueAt: next, lastRunAt: runAtMs);
  }

  /// 生成一笔待保存的流水。到期提醒点「入账」时调用。
  TransactionModel toTransaction({int? nowMs, DateTime? date}) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final DateTime when =
        date ?? DateTime.fromMillisecondsSinceEpoch(nextDueAt);
    return TransactionModel.createFromCents(
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note ?? name,
      date: when.millisecondsSinceEpoch,
      sourceType: TransactionSource.manual,
      nowMs: stamp,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is RecurringPlanModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'RecurringPlanModel(id: $id, name: $name, $frequencyLabel, due: $nextDueAt)';
}
