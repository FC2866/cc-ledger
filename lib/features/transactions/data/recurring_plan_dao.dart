import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../domain/recurrence_schedule.dart';
import 'models/recurring_plan_model.dart';

/// 周期账单计划读写（指令 22）。
class RecurringPlanDao {
  RecurringPlanDao({Database? database}) : _injected = database;

  final Database? _injected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 全部计划：启用的在前，同类按到期日从早到晚。
  Future<List<RecurringPlanModel>> getAll() async {
    final rows = await _db.query(
      'recurring_plans',
      orderBy: 'is_enabled DESC, next_due_at ASC, created_at ASC',
    );
    return rows.map(RecurringPlanModel.fromMap).toList(growable: false);
  }

  /// 已到期且启用的计划（首页提醒用）。
  ///
  /// 到期判断用「当天零点 <= 今天零点」，所以在 SQL 里把 now 抬到当天 23:59:59
  /// 再比较 —— 这样能用上 idx_recurring_due 索引，不必把全表捞回 Dart 再过滤。
  Future<List<RecurringPlanModel>> getDue(int nowMs) async {
    final int endOfToday = RecurrenceSchedule.startOfDayMs(nowMs) +
        Duration.millisecondsPerDay -
        1;
    final rows = await _db.query(
      'recurring_plans',
      where: 'is_enabled = 1 AND next_due_at <= ?',
      whereArgs: <Object?>[endOfToday],
      orderBy: 'next_due_at ASC',
    );
    return rows.map(RecurringPlanModel.fromMap).toList(growable: false);
  }

  /// 周期计划总数（家底页用）。
  Future<int> count() async {
    final rows =
        await _db.rawQuery('SELECT COUNT(*) AS c FROM recurring_plans');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<RecurringPlanModel?> getById(String id) async {
    final rows = await _db.query(
      'recurring_plans',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RecurringPlanModel.fromMap(rows.first);
  }

  Future<void> insert(RecurringPlanModel plan) async {
    await _db.insert('recurring_plans', plan.toMap());
  }

  Future<void> update(RecurringPlanModel plan) async {
    await _db.update(
      'recurring_plans',
      plan.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[plan.id],
    );
  }

  /// 删除计划，同时把它已经铺出来的草稿保留下来。
  ///
  /// 草稿不跟着消失：用户可能已经在首页看到「有 1 笔待确认」，
  /// 删计划时顺手把草稿也删了，等于静默吞掉一条提醒。
  /// 这里把 plan_id 置空，让它变成孤儿草稿 —— confirm 里本来就有这条分支
  /// （照样记账，只是不再推进到期日）。
  ///
  /// 两条语句必须在同一个事务里：recurring_drafts.plan_id 是真外键
  /// （AppDatabase 的 _onConfigure 开了 PRAGMA foreign_keys），
  /// 先删计划会直接抛 787 外键约束失败。
  Future<void> delete(String id) async {
    await _db.transaction((Transaction txn) async {
      await txn.update(
        'recurring_drafts',
        <String, Object?>{'plan_id': null},
        where: 'plan_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete(
        'recurring_plans',
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await _db.update(
      'recurring_plans',
      <String, Object?>{'is_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 记录一次入账，并把 next_due_at 推进到下一次。
  ///
  /// 到期日推进放在 DAO 而不是 UI：入账和推进必须是同一步，
  /// 分两处写很容易出现「账记了、提醒还在」——用户会重复记两次。
  Future<RecurringPlanModel> markRun(
    RecurringPlanModel plan, {
    required int runAtMs,
  }) async {
    final RecurringPlanModel next = plan.afterRun(runAtMs: runAtMs);
    await update(next);
    return next;
  }
}
