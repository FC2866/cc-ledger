import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/transaction_dao.dart';

/// 全账本的标签词典：每个标签挂了多少笔（V7 三）。
///
/// 【为什么固定用 LedgerScope.all】标签是**跨视角的词汇表**：
/// 「进货」这个标签在个人日常和夜市摊项目里是同一个词。如果跟着当前
/// 视角走，用户切到项目视角后会发现「进货」不见了、再切回来又出现，
/// 管理页上还会出现「同一个标签两个笔数」的幻觉。
///
/// watch [ledgerRevisionProvider]：改一笔带标签的账，词典跟着变。
final FutureProvider<Map<String, int>> tagCountsProvider =
    FutureProvider<Map<String, int>>((Ref ref) async {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(transactionDaoProvider).queryTagCounts(
        scope: LedgerScope.all,
      );
});

/// 标签按「用得多的在前」排好序的列表。
///
/// 排序放在这一层而不是各个页面里：记账页的建议、管理页的列表、
/// 搜索页的提示都读同一份顺序，否则同一个标签在三处的相对位置不一样，
/// 用户的手指会记错。
final Provider<List<MapEntry<String, int>>> sortedTagListProvider =
    Provider<List<MapEntry<String, int>>>((Ref ref) {
  final Map<String, int> counts =
      ref.watch(tagCountsProvider).valueOrNull ?? const <String, int>{};
  final List<MapEntry<String, int>> entries = counts.entries.toList()
    ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
      final int byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return List<MapEntry<String, int>>.unmodifiable(entries);
});
