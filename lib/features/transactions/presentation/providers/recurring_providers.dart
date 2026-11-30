import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/recurring_plan_model.dart';
import '../../data/models/transaction_model.dart';
import 'transaction_providers.dart';

/// 周期账单计划列表（指令 22 一②）。
class RecurringPlanNotifier extends AsyncNotifier<List<RecurringPlanModel>> {
  @override
  Future<List<RecurringPlanModel>> build() {
    return ref.watch(recurringPlanDaoProvider).getAll();
  }

  Future<void> addPlan(RecurringPlanModel plan) async {
    await ref.read(recurringPlanDaoProvider).insert(plan);
    _afterWrite();
  }

  Future<void> updatePlan(RecurringPlanModel plan) async {
    await ref.read(recurringPlanDaoProvider).update(plan);
    _afterWrite();
  }

  Future<void> deletePlan(String id) async {
    await ref.read(recurringPlanDaoProvider).delete(id);
    _afterWrite();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await ref.read(recurringPlanDaoProvider).setEnabled(id, enabled);
    _afterWrite();
  }

  /// 到期一键入账。
  ///
  /// 顺序刻意是「先记账、再推进到期日」：
  /// 反过来的话，记账失败会白白吃掉一期账单，用户连补记的提示都看不到；
  /// 而这个顺序最坏情况只是「账记上了、提醒还在」，用户看得到那笔账，
  /// 点一下「跳过」就能收尾 —— 两种失败里这是更好的一种。
  ///
  /// 两步不能合并进一个 sqflite 事务：`insertTransaction` 自己开了事务，
  /// 同连接嵌套 `db.transaction` 会互等死锁。
  Future<TransactionModel> runNow(RecurringPlanModel plan, {int? nowMs}) async {
    final int stamp = nowMs ?? ref.read(nowMsProvider)();
    final TransactionModel draft = plan.toTransaction(nowMs: stamp);
    final TransactionModel saved = await ref
        .read(transactionListNotifierProvider.notifier)
        .addTransaction(draft);
    await ref.read(recurringPlanDaoProvider).markRun(plan, runAtMs: stamp);
    _afterWrite();
    return saved;
  }

  /// 只推进到期日、不记账（用户选了「这期不用记」）。
  Future<void> skipOnce(RecurringPlanModel plan, {int? nowMs}) async {
    final int stamp = nowMs ?? ref.read(nowMsProvider)();
    await ref.read(recurringPlanDaoProvider).markRun(plan, runAtMs: stamp);
    _afterWrite();
  }

  void _afterWrite() {
    ref.invalidateSelf();
    ref.read(ledgerRevisionProvider.notifier).bump();
  }
}

final recurringPlanListProvider =
    AsyncNotifierProvider<RecurringPlanNotifier, List<RecurringPlanModel>>(
  RecurringPlanNotifier.new,
);

/// 今天已到期的计划（首页提醒条用）。
///
/// watch 时钟 provider 而不是在 build 里读 `DateTime.now()`：
/// 测试可以把时钟钉死，断言「11 月 29 日那天有几条到期」。
final dueRecurringPlansProvider =
    FutureProvider<List<RecurringPlanModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final int nowMs = ref.watch(nowMsProvider)();
  return ref.watch(recurringPlanDaoProvider).getDue(nowMs);
});
