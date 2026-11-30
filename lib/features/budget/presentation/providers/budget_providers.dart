import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/budget_dao.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../data/models/budget_models.dart';
import '../../domain/budget_status.dart';

/// 当前月份的预算快照：总额度 + 已用 + 各分类额度与已用。
///
/// 【为什么复用 dashboardMonthProvider 而不是自己再存一份月份】
/// 首页摘要卡上的月份步进器已经在改这个值。预算环就长在摘要卡下面，
/// 用户翻到十月时，如果预算还停在十一月，两个数字说的不是同一个月 ——
/// 这种「同一屏两个时间基准」是最难被用户说清楚、也最难查的错。
///
/// 【为什么已用金额现算而不是存进 budget_months】
/// 已用是 transactions 的派生量。存下来意味着每次增删改流水都要回头
/// 维护它，漏一处就是「预算说花了 800，明细加起来 950」。
///
/// watch ledgerRevisionProvider：任何一次记账/改账/删账都会 +1，
/// 环形跟着刷新，不需要记账页知道预算的存在。
final budgetSnapshotProvider = FutureProvider<BudgetSnapshot>((Ref ref) async {
  final DateTime month = ref.watch(dashboardMonthProvider);
  final LedgerScopeSelection selection = ref.watch(activeLedgerScopeProvider);
  ref.watch(ledgerRevisionProvider);

  // 项目视角但没选项目：非法态，返回空快照而不是抛错。
  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return BudgetSnapshot.empty;
  }

  final String key = BudgetMonthModel.monthKeyOf(month);
  final BudgetDao dao = ref.watch(budgetDaoProvider);

  final List<Object?> results = await Future.wait<Object?>(<Future<Object?>>[
    dao.getMonth(key),
    dao.spentCents(
      month: key,
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
    ),
    dao.getCategoryBudgets(key),
    dao.spentByCategory(
      month: key,
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
    ),
  ]);

  final BudgetMonthModel? row = results[0] as BudgetMonthModel?;
  final List<CategoryBudgetModel> categories =
      results[2] as List<CategoryBudgetModel>;
  final Map<String, int> spent = results[3] as Map<String, int>;

  return BudgetSnapshot(
    month: key,
    limitCents: row?.limitCents ?? 0,
    spentCents: (results[1] as int?) ?? 0,
    categoryLimits: <String, int>{
      for (final CategoryBudgetModel b in categories)
        b.categoryId: b.limitCents,
    },
    categorySpent: spent,
  );
});

/// 只取「有没有设过预算」这个布尔，给首页决定要不要画那块。
///
/// 单独一个 provider 是为了让「没设预算」的首页不因为等待完整快照
/// 而空转一帧 —— 它只需要一个布尔。
final budgetConfiguredProvider = Provider<bool>((Ref ref) {
  final BudgetSnapshot? snapshot =
      ref.watch(budgetSnapshotProvider).valueOrNull;
  return snapshot != null && snapshot.limitCents > 0;
});
