import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/recurring_draft_model.dart';
import '../../data/models/recurring_plan_model.dart';
import 'recurring_providers.dart';
import 'transaction_providers.dart';

/// 待确认草稿列表（指令 23 二②）。
///
/// 每次读写后都 invalidateSelf + bump 账目版本号：
/// 确认一笔草稿就是记了一笔账，账户余额、项目盈亏、首页摘要
/// 全都得跟着动，只刷自己会留下一屏旧数字。
class RecurringDraftNotifier extends AsyncNotifier<List<RecurringDraftModel>> {
  @override
  Future<List<RecurringDraftModel>> build() {
    return ref.watch(recurringDraftDaoProvider).getAll();
  }

  /// 把「已到期但还没铺过草稿」的计划铺成草稿。
  ///
  /// 幂等：同计划 + 同 due_at 已经有草稿就跳过。首页每次进入都会调它，
  /// 没有这道去重就会每进一次多一条，列表越滚越长。
  ///
  /// 返回新铺出来的条数（0 表示没什么可做的，调用方据此决定要不要提示）。
  Future<int> syncDuePlans({int? nowMs}) async {
    final int stamp = nowMs ?? ref.read(nowMsProvider)();
    final List<RecurringPlanModel> due =
        await ref.read(recurringPlanDaoProvider).getDue(stamp);
    if (due.isEmpty) return 0;

    final dao = ref.read(recurringDraftDaoProvider);
    int created = 0;
    for (final RecurringPlanModel plan in due) {
      if (await dao.existsForPlan(plan.id, plan.nextDueAt)) continue;
      await dao.insert(
        RecurringDraftModel.fromPlan(plan, nowMs: stamp),
      );
      created++;
    }
    if (created > 0) _afterWrite();
    return created;
  }

  /// 确认一笔草稿：转成真实流水、推进来源计划的到期日、删掉草稿。
  ///
  /// 顺序与 [RecurringPlanNotifier.runNow] 一致 —— 先记账、再推进到期日。
  /// 反过来的话记账失败会白吃掉一期账单；这个顺序最坏只是
  /// 「账记上了、提醒还在」，用户看得到那笔账。
  ///
  /// 三步不能合并成一个 sqflite 事务：insertTransaction 自己开事务，
  /// 同连接嵌套 db.transaction 会互等死锁。
  Future<void> confirm(RecurringDraftModel draft, {int? nowMs}) async {
    final int stamp = nowMs ?? ref.read(nowMsProvider)();
    await ref
        .read(transactionListNotifierProvider.notifier)
        .addTransaction(draft.toTransaction(nowMs: stamp));

    final String? planId = draft.planId;
    if (planId != null) {
      final RecurringPlanModel? plan =
          await ref.read(recurringPlanDaoProvider).getById(planId);
      // 计划可能已被删除（草稿是孤儿），此时只记账、不动计划。
      if (plan != null) {
        await ref.read(recurringPlanDaoProvider).markRun(plan, runAtMs: stamp);
      }
    }

    await ref.read(recurringDraftDaoProvider).delete(draft.id);
    _afterWrite();
  }

  /// 批量确认。
  ///
  /// 逐笔走 [confirm] 而不是拼一条大 SQL：每一笔都要动余额、都要推进
  /// 各自的计划到期日，这些是业务逻辑不是批量语句能表达的。
  /// 中途某一笔失败就停在那儿并把已成功的部分保留 —— 用户重进页面
  /// 能看到还剩几条，不会重复确认（已确认的草稿已经被删了）。
  Future<int> confirmMany(
    Iterable<RecurringDraftModel> drafts, {
    int? nowMs,
  }) async {
    int done = 0;
    for (final RecurringDraftModel draft in drafts) {
      await confirm(draft, nowMs: nowMs);
      done++;
    }
    return done;
  }

  /// 忽略一笔（不记账，只把草稿标成 ignored 后删掉）。
  ///
  /// 直接删而不是留 ignored 行：用户点「不用记」的意思是这一期不存在，
  /// 留一行灰记录只会在下次统计时又要额外过滤一遍。
  Future<void> ignore(RecurringDraftModel draft) async {
    await ref.read(recurringDraftDaoProvider).delete(draft.id);
    _afterWrite();
  }

  Future<int> ignoreMany(Iterable<RecurringDraftModel> drafts) async {
    final List<String> ids =
        drafts.map((RecurringDraftModel d) => d.id).toList(growable: false);
    if (ids.isEmpty) return 0;
    final int removed =
        await ref.read(recurringDraftDaoProvider).deleteMany(ids);
    if (removed > 0) _afterWrite();
    return removed;
  }

  void _afterWrite() {
    ref.invalidateSelf();
    ref.read(ledgerRevisionProvider.notifier).bump();
  }
}

final recurringDraftListProvider =
    AsyncNotifierProvider<RecurringDraftNotifier, List<RecurringDraftModel>>(
  RecurringDraftNotifier.new,
);

/// 待确认条数（首页横幅只显示一个数字时用它，避免整表重建）。
final pendingDraftCountProvider = FutureProvider<int>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(recurringDraftDaoProvider).countPending();
});
