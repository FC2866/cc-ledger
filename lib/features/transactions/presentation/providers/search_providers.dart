import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/transaction_model.dart';
import '../../domain/transaction_filter.dart';

/// 搜索页的关键词（V7 一）。
///
/// 【为什么不复用 transactionFilterProvider】那个是「流水页正在生效的
/// 筛选条件」：用户搜完一段话点返回，流水页如果突然只剩三笔，会以为
/// 自己把账弄丢了。搜索是**一次性的临时查询**，它有自己的输入框、
/// 自己的生命周期，关掉就该消失 —— 所以单独一个 provider。
///
/// 【为什么是 autoDispose】「关掉就该消失」这件事由 Riverpod 自己保证，
/// 而不是由页面在 dispose 里手动 clear()。手动清空看着等价，实际不行：
/// ConsumerState 的 dispose 阶段 element 已经标记为 disposed，此时
/// `ref.read` 会抛 `Bad state: Cannot use "ref" after the widget was
/// disposed.`。autoDispose 让「最后一个监听者消失」成为清理时机，
/// 页面什么都不用做。
class SearchKeyword extends AutoDisposeNotifier<String> {
  @override
  String build() => '';

  void set(String value) {
    if (state == value) return;
    state = value;
  }

  void clear() => set('');
}

final searchKeywordProvider =
    NotifierProvider.autoDispose<SearchKeyword, String>(SearchKeyword.new);

/// 搜索结果。
///
/// 【为什么关键词走参数而不是读 provider】带上参数以后，每个词的结果
/// 各自独立：改一个字就是一个新的查询，旧词的结果不会在两次输入之间
/// 短暂顶到屏幕上（`AsyncValue` 在重新计算时会保留上一份 data，
/// 直接 watch 一个会被改写的 provider，用户会看到「旧结果 + 新输入」
/// 的错配帧）。autoDispose 保证旧词的 element 没人监听即释放，
/// 不会为每个打过半截的词都留一份缓存。
///
/// 关键词为空时不查库：返回空列表，页面据此显示「搜点什么」的引导，
/// 而不是把整本账倒出来当结果 —— 那不是搜索，是首页。
///
/// 查询走 [TransactionDao.queryTransactions] 的 keyword 分支，和流水页
/// 筛选面板里那个关键词框是同一段 SQL：备注、原始输入、标签三处都搜。
final searchResultsProvider = FutureProvider.autoDispose
    .family<List<TransactionModel>, String>((Ref ref, String rawKeyword) async {
  final String keyword = rawKeyword.trim();
  if (keyword.isEmpty) return const <TransactionModel>[];

  final selection = ref.watch(activeLedgerScopeProvider);
  ref.watch(ledgerRevisionProvider);

  if (selection.isProjectMode && selection.effectiveProjectId == null) {
    return const <TransactionModel>[];
  }

  return ref.watch(transactionDaoProvider).queryTransactions(
        scope: selection.scope,
        projectId: selection.effectiveProjectId,
        filter: TransactionFilter(keyword: keyword),
      );
});
