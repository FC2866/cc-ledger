import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../domain/analytics_span.dart';
import '../../domain/category_breakdown.dart';
import 'analytics_prefs_store.dart';
import 'analytics_providers.dart';

/// 构成卡的「看支出还是看收入」（首页）。
///
/// 【为什么支出与收入要分开】合成一张双环图看起来聪明，实际读不动：
/// 两个环的扇区不在同一角度上，比较任何两类都要靠眼睛去对齐。
/// 分开之后每一次只看一件事，切换成本是一次点击。
class BreakdownTypeNotifier extends Notifier<TransactionType> {
  @override
  TransactionType build() => TransactionType.expense;

  void select(TransactionType type) {
    if (state == type) return;
    // 转账不参与构成：钱从左口袋到右口袋，计进任何一瓣都会把总额说多。
    if (type == TransactionType.transfer) return;
    state = type;
  }
}

/// 首页构成卡的尺度：只给周与月。
///
/// 【为什么不给日与年】日尺度在首页是一句话的事（今天几笔），做成环
/// 形图只会有两三瓣；年尺度则与「这个月花了多少」的上下文冲突。
/// 想看日与年，复盘页那张卡有四档。
class HomeBreakdownScaleNotifier extends Notifier<BreakdownScale> {
  @override
  BreakdownScale build() => BreakdownScale.month;

  void select(BreakdownScale scale) {
    if (state == scale) return;
    if (scale != BreakdownScale.week && scale != BreakdownScale.month) return;
    state = scale;
  }
}

final homeBreakdownTypeProvider =
    NotifierProvider<BreakdownTypeNotifier, TransactionType>(
  BreakdownTypeNotifier.new,
);

final homeBreakdownScaleProvider =
    NotifierProvider<HomeBreakdownScaleNotifier, BreakdownScale>(
  HomeBreakdownScaleNotifier.new,
);

/// 首页构成。
///
/// 【为什么月尺度复用 dashboardMonthRowsProvider】那个 provider 拿到的
/// 正好就是所选月份的全量流水，构成要的窗口与它完全一致。再查一遍库
/// 会在每次翻月时白跑两条同区间查询。周尺度可能跨月（12 月 29 日那周
/// 伸到 1 月），只能自己按窗口查一次。
final homeBreakdownProvider = FutureProvider<BreakdownResult>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final DateTime month = ref.watch(dashboardMonthProvider);
  final BreakdownScale scale = ref.watch(homeBreakdownScaleProvider);
  final TransactionType type = ref.watch(homeBreakdownTypeProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return BreakdownResult.empty;
  }

  final DateTime anchor = breakdownAnchorFor(month, scale: scale);
  final Map<String, CategoryModel> categories = ref.watch(categoryMapProvider);

  final List<TransactionModel> rows;
  if (scale == BreakdownScale.month) {
    rows = await ref.watch(dashboardMonthRowsProvider.future);
  } else {
    final DateTime start = breakdownWindowStart(anchor, scale);
    final DateTime end = breakdownWindowEnd(start, scale);
    rows = await ref.watch(transactionDaoProvider).getTransactions(
          scope: selection.scope,
          projectId: selection.effectiveProjectId,
          startDate: start.millisecondsSinceEpoch,
          endDate: end.millisecondsSinceEpoch,
        );
  }

  return BreakdownCalculator.compute(
    rows,
    anchor: anchor,
    scale: scale,
    type: type,
    categories: categories,
  );
});

/// 复盘页构成卡的尺度（V19 起只有月 / 年两档，且由页头口径决定）。
///
/// 【为什么不再让卡片自己选四档】复盘页左上角已经在选「月还是年」，
/// 卡片再挂一个日/周/月/年，同一个「看多长一段」就有了两个开关，
/// 且两者可以互相矛盾（页头写「2026 年」，卡片偏要说「今天」）。
/// 现在页头是唯一入口：月口径 → 月扇区，年口径 → 年扇区。
final analyticsBreakdownScaleProvider = Provider<BreakdownScale>((Ref ref) {
  return ref.watch(analyticsSpanProvider) == AnalyticsSpan.year
      ? BreakdownScale.year
      : BreakdownScale.month;
});

/// 复盘页构成卡的收支档位（V22 / L16 起带记忆）。
///
/// 【为什么是一个子类，而不是让 [BreakdownTypeNotifier] 自己读写盘】
/// 那个类同时被首页那张构成卡实例化。首页只有周/月两个尺度、复盘有日/周/
/// 月/年，两页本来就是各看各的；如果父类去落盘，用户在复盘里切到「收入」
/// 会让首页那张卡下次开 App 也变收入，而首页的默认语境是「这个月花了多少」。
/// 子类只改行为、共享实现，是对「同一种状态、两处生命周期」最省事的表达。
class AnalyticsBreakdownTypeNotifier extends BreakdownTypeNotifier {
  @override
  TransactionType build() => ref.read(analyticsPrefsProvider).breakdownType;

  @override
  void select(TransactionType type) {
    super.select(type);
    // super 会拒掉「同值」与「转账」，被拒时 state 没变，不该写盘。
    if (state != type) return;
    unawaited(ref.read(analyticsPrefsStoreProvider).saveBreakdownType(type));
  }
}

final analyticsBreakdownTypeProvider =
    NotifierProvider<AnalyticsBreakdownTypeNotifier, TransactionType>(
  AnalyticsBreakdownTypeNotifier.new,
);

/// 复盘页构成。
///
/// 数据源用 [analyticsTransactionsProvider]（全盘、不限区间）——
/// 它本来就一次取全表，日/周/月/年四个窗口都在里面筛，切换尺度零查询。
final analyticsBreakdownProvider = FutureProvider<BreakdownResult>((
  Ref ref,
) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  final DateTime month = ref.watch(analyticsMonthProvider);
  final BreakdownScale scale = ref.watch(analyticsBreakdownScaleProvider);
  final TransactionType type = ref.watch(analyticsBreakdownTypeProvider);
  final Map<String, CategoryModel> categories =
      ref.watch(categoryMapForAnalyticsProvider);

  final DateTime anchor = breakdownAnchorFor(month, scale: scale);
  return BreakdownCalculator.compute(
    rows,
    anchor: anchor,
    scale: scale,
    type: type,
    categories: categories,
  );
});
