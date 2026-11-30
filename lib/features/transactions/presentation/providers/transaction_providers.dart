import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/transaction_model.dart';

/// 交易流水列表（当前视角下）。
///
/// `build()` 里 watch `activeLedgerScopeProvider` —— 视角一变，Riverpod 自动
/// 重建这个 Notifier 并重新查库，调用方不需要手动触发刷新。
class TransactionListNotifier extends AsyncNotifier<List<TransactionModel>> {
  @override
  Future<List<TransactionModel>> build() async {
    final selection = ref.watch(activeLedgerScopeProvider);

    // 项目视角但项目 id 缺失：返回空列表而不是抛错。
    // 这是 UI 的中间态（用户刚点进项目页、id 还没传进来），
    // 抛错会把整页炸掉，而空列表能正常渲染骨架。
    if (selection.isProjectMode && selection.effectiveProjectId == null) {
      return const <TransactionModel>[];
    }

    return ref.watch(transactionDaoProvider).getTransactions(
          scope: selection.scope,
          projectId: selection.effectiveProjectId,
        );
  }

  /// 记一笔。落库成功后刷新自己并 bump 账目版本号。
  Future<TransactionModel> addTransaction(TransactionModel transaction) async {
    final saved =
        await ref.read(transactionDaoProvider).insertTransaction(transaction);
    // 【V26 / V-5】记下「刚落下的是哪一笔」，列表用它点一次落笔光效。
    // 放在 _afterWrite() 之前：invalidateSelf 会让列表立刻重建，
    // 重建时读到 null 就没有那道光。
    ref.read(recentlyAddedTransactionProvider.notifier).mark(saved.id);
    _afterWrite();
    return saved;
  }

  /// 改一笔。冲正旧值 + 应用新值都在 DAO 的事务里完成，
  /// 这里只负责刷新自己与通知派生状态。
  Future<TransactionModel> updateTransaction(
    TransactionModel transaction,
  ) async {
    final saved =
        await ref.read(transactionDaoProvider).updateTransaction(transaction);
    _afterWrite();
    return saved;
  }

  /// 删一笔。余额回滚在 DAO 的事务里完成，这里只负责通知 UI。
  Future<void> deleteTransaction(String id) async {
    await ref.read(transactionDaoProvider).deleteTransaction(id);
    _afterWrite();
  }

  /// 写后刷新。
  ///
  /// - `invalidateSelf()`：只重查流水列表，精确刷新。
  /// - `bump()`：通知账户余额、项目盈亏这些**派生**状态。
  ///
  /// 顺序不能反：先 invalidateSelf 再 bump，避免 bump 引发的下游重建
  /// 读到还没失效的旧流水缓存。
  void _afterWrite() {
    ref.invalidateSelf();
    ref.read(ledgerRevisionProvider.notifier).bump();
  }
}

final transactionListNotifierProvider =
    AsyncNotifierProvider<TransactionListNotifier, List<TransactionModel>>(
  TransactionListNotifier.new,
);

/// 刚刚记下的那一笔的 id（V26 / V-5）。
///
/// 【为什么要留一段时间再清】光效 600ms 就扫完了，但清得太快会让
/// 「列表重建 → 行内 State 换类型 → 动画被销毁」发生在半途，
/// 光带会停在半路上不消失。1.2s 是「扫完 + 留一点缓冲」的两倍。
///
/// 【为什么不用时间戳比较】时间戳要靠 DateTime.now()，而列表本身
/// 不该在 build 里读时钟 —— 滚动时每帧读一次，既不稳也测不了。
class RecentlyAddedTransaction extends Notifier<String?> {
  Timer? _timer;

  @override
  String? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  void mark(String id) {
    _timer?.cancel();
    state = id;
    _timer = Timer(const Duration(milliseconds: 1200), () {
      if (state == id) state = null;
    });
  }
}

final recentlyAddedTransactionProvider =
    NotifierProvider<RecentlyAddedTransaction, String?>(
  RecentlyAddedTransaction.new,
);
