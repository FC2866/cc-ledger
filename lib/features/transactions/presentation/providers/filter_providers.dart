import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/transaction_model.dart';
import '../../domain/transaction_filter.dart';
import 'transaction_providers.dart';

/// 流水筛选条件（指令 22 二①）。
///
/// 筛选是纯 UI 状态，不该进数据库也不该被 invalidate 清掉：
/// 用户设好条件去改了一笔账，回来条件还在才符合预期。
///
/// 刻意不提供「按字段打补丁」的方法：`TransactionFilter.copyWith` 的
/// 「未设置」哨兵是它库内私有的常量，外部再传一个同名的 Object 进去
/// 不会命中 `identical` 判断，反而会把该字段覆盖成那个哨兵对象。
/// 改条件一律走 `state.copyWith(...)` 再 `setFilter`。
class TransactionFilterNotifier extends Notifier<TransactionFilter> {
  @override
  TransactionFilter build() => const TransactionFilter();

  void setFilter(TransactionFilter filter) => state = filter;

  void clear() => state = const TransactionFilter();

  /// 把筛选区间钉成「正好一个月」（V53）。
  ///
  /// 复盘页的第四段（流水）复用了这个筛选器当月份口径：那边翻月翻的是
  /// analyticsMonthProvider，落到列表上必须变成一条区间，否则「页头写
  /// 2026 年 12 月、列表里却是全部时间」。
  ///
  /// 只改起止两天，别的条件原样留着 —— 用户在流水里筛了分类，翻个月
  /// 不该把分类也清掉。
  void setMonth(DateTime month) {
    final DateTime from = DateTime(month.year, month.month);
    state = state.copyWith(
      startDate: from.millisecondsSinceEpoch,
      endDate: DateTime(month.year, month.month + 1).millisecondsSinceEpoch - 1,
    );
  }
}

/// 流水页是不是在批量模式（V53）。
///
/// 【为什么从页面 State 提到 provider】原来它活在 TransactionListScreen 的
/// State 里，注释写着「离开这一页就该退出批量模式」—— 可这一页嵌在
/// IndexedStack 里，切 tab 只换 index，State 不销毁，dispose 永远不跑。
/// 于是「点了全选再切页」时，选中集合还在，壳层按「选中集合非空」收起
/// 悬浮底栏，切到哪都看不到导航栏，只有再回流水点一次退出才恢复。
///
/// 提到 provider 之后壳层能直接读到它，切页时一次清干净。
class BatchModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;

  /// 退出批量：模式与选中集合一起收，少清一个就会留下半截状态。
  void exit() {
    state = false;
    ref.read(batchSelectionProvider.notifier).clear();
  }
}

final batchModeProvider =
    NotifierProvider<BatchModeNotifier, bool>(BatchModeNotifier.new);

final transactionFilterProvider =
    NotifierProvider<TransactionFilterNotifier, TransactionFilter>(
  TransactionFilterNotifier.new,
);

/// 按当前视角 + 当前筛选条件查出来的流水。
///
/// 与 [transactionListNotifierProvider] 的区别：那个是「这一档的全部流水」，
/// 这个是「筛过之后的那部分」。列表页仍然用前者，筛选结果与批量操作用后者。
final filteredTransactionsProvider =
    FutureProvider<List<TransactionModel>>((ref) async {
  final selection = ref.watch(activeLedgerScopeProvider);
  final TransactionFilter filter = ref.watch(transactionFilterProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return const <TransactionModel>[];
  }

  return ref.watch(transactionDaoProvider).queryTransactions(
        scope: selection.scope,
        projectId: selection.effectiveProjectId,
        filter: filter,
      );
});

/// 筛选面板里「哪些分组是展开的」（V5 三①）。
///
/// 改之前展开态是面板自己的 State 字段：关一次面板，下次重开就退回
/// 「类型 + 日期」两组。可多维筛选是**来回调**的 —— 先按分类看，
/// 再收窄到某个账户，两次之间面板必然要关。每次都得把折叠的分组
/// 重新点开，等于每调一次维度收一次费。
///
/// 提到 provider 之后，展开态跟着「这个会话里的筛选习惯」走，
/// 但**不跟筛选条件一起清**：「重置」清的是条件，不是我看惯了哪几组。
class FilterExpandedNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{'type', 'date'};

  void toggle(String groupId) {
    final Set<String> next = Set<String>.of(state);
    if (!next.remove(groupId)) next.add(groupId);
    state = next;
  }

  /// 打开面板时把「已有值的分组」补进来 —— 否则用户看不到自己上次设了什么，
  /// 只看到一个数字角标。
  void reveal(Iterable<String> groupIds) {
    if (groupIds.isEmpty) return;
    final Set<String> next = Set<String>.of(state)..addAll(groupIds);
    if (next.length == state.length) return;
    state = next;
  }
}

final filterExpandedGroupsProvider =
    NotifierProvider<FilterExpandedNotifier, Set<String>>(
  FilterExpandedNotifier.new,
);

/// 批量选择态（指令 22 二②）。
///
/// 单独一个 Notifier 而不是塞进列表页的 State：批量条在 AppBar 里、
/// 列表项在 body 里，两者都要读同一份选中集合。
class BatchSelectionNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void toggle(String id) {
    final Set<String> next = Set<String>.of(state);
    if (!next.remove(id)) next.add(id);
    state = next;
  }

  void selectAll(Iterable<String> ids) => state = Set<String>.of(ids);

  void clear() => state = const <String>{};
}

final batchSelectionProvider =
    NotifierProvider<BatchSelectionNotifier, Set<String>>(
  BatchSelectionNotifier.new,
);

/// 批量写操作。
///
/// 全部落在 [TransactionDao.batchUpdate] / [TransactionDao.deleteTransactions]
/// 的**单个数据库事务**里：中途任何一笔失败，整批回滚，
/// 不会出现「前五笔改完了、第六笔报错」这种半截状态。
class BatchActionNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  Future<int> changeProject(
    Iterable<String> ids, {
    String? newProjectId,
    bool clearProject = false,
  }) {
    return _run<int>(() {
      return ref.read(transactionDaoProvider).batchUpdate(
            ids: ids,
            newProjectId: newProjectId,
            clearProject: clearProject,
          );
    });
  }

  Future<int> changeAccount(Iterable<String> ids, String newAccountId) {
    return _run<int>(() {
      return ref.read(transactionDaoProvider).batchUpdate(
            ids: ids,
            newAccountId: newAccountId,
          );
    });
  }

  Future<int> changeCategory(Iterable<String> ids, String newCategoryId) {
    return _run<int>(() {
      return ref.read(transactionDaoProvider).batchUpdate(
            ids: ids,
            newCategoryId: newCategoryId,
          );
    });
  }

  Future<int> deleteMany(Iterable<String> ids) {
    return _run<int>(() {
      return ref.read(transactionDaoProvider).deleteTransactions(ids);
    });
  }

  /// 统一收口：跑操作 → 刷新自己 → 刷新流水 → bump 派生状态。
  Future<T> _run<T>(Future<T> Function() action) async {
    state = const AsyncValue<void>.loading();
    try {
      final T result = await action();
      ref.invalidate(transactionListNotifierProvider);
      ref.invalidate(filteredTransactionsProvider);
      ref.read(ledgerRevisionProvider.notifier).bump();
      state = const AsyncValue<void>.data(null);
      return result;
    } catch (error, stack) {
      state = AsyncValue<void>.error(error, stack);
      rethrow;
    }
  }
}

final batchActionProvider =
    AsyncNotifierProvider<BatchActionNotifier, void>(BatchActionNotifier.new);
