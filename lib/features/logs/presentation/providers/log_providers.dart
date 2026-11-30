import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/operation_log_model.dart';
import '../../domain/log_filter.dart';

/// 日志页一次拉多少条。
///
/// 200 条足够覆盖「最近这几周我干了什么」；再多就是无限滚动的伪需求，
/// 而且全量日志在库里本来就会被 prune 到 2000 条以内。
const int kLogPageSize = 200;

/// 日志页当前的筛选条件（V22 L10）。
///
/// 【为什么筛选放在 provider 而不是页面的 State】筛选决定的是「查哪一批」，
/// 属于数据层；页面 State 只该记「筛选条展开没展开」。而且 provider 里
/// 改条件会自动让 [operationLogListProvider] 重查，不用手工 invalidate。
class LogFilterNotifier extends Notifier<LogFilter> {
  @override
  LogFilter build() => const LogFilter();

  void setAction(OperationAction? action) {
    final LogFilter next = state.copyWith(action: action);
    if (next == state) return;
    state = next;
  }

  void setTargetType(OperationTarget? targetType) {
    final LogFilter next = state.copyWith(targetType: targetType);
    if (next == state) return;
    state = next;
  }

  void setRange(LogTimeRange range) {
    if (state.range == range) return;
    state = state.copyWith(range: range);
  }

  /// 清回「全部」。[range] 一起清：只清动作、留着时间窗口，用户会以为
  /// 「清除筛选」没生效。
  void reset() {
    if (state.isEmpty) return;
    state = const LogFilter();
  }
}

final logFilterProvider =
    NotifierProvider<LogFilterNotifier, LogFilter>(LogFilterNotifier.new);

/// 操作日志列表（按时间倒序，最多 [kLogPageSize] 条）。
///
/// 【为什么只 watch 一个版本号】日志是写操作的副产品，任何一次写都会
/// bump `ledgerRevisionProvider`（记账、平账、预算、回滚都走这条路），
/// 所以这里跟它对齐就够了，不必再给日志单独造一个刷新信号。
///
/// 【V22 L10 起多 watch 一个筛选条件】条件变了要重查，这是唯一正确的反应 ——
/// 页面自己去 invalidate 会在筛选条还没重建完时就触发一次空查询。
class OperationLogListNotifier extends AsyncNotifier<List<OperationLogModel>> {
  @override
  Future<List<OperationLogModel>> build() async {
    ref.watch(ledgerRevisionProvider);
    final LogFilter filter = ref.watch(logFilterProvider);
    return ref.watch(operationLogDaoProvider).listFiltered(
          action: filter.action,
          targetType: filter.targetType,
          sinceMs: filter.range.sinceMs(DateTime.now()),
          limit: kLogPageSize,
        );
  }

  /// 清空全部日志。日志是给人看的审计记录，清空不影响任何账目数据。
  Future<void> clear() async {
    await ref.read(operationLogDaoProvider).clear();
    ref.invalidateSelf();
  }
}

final operationLogListProvider =
    AsyncNotifierProvider<OperationLogListNotifier, List<OperationLogModel>>(
  OperationLogListNotifier.new,
);

/// 日志条数（设置页与页面顶部用）。
final operationLogCountProvider = FutureProvider<int>((ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(operationLogDaoProvider).count();
});
