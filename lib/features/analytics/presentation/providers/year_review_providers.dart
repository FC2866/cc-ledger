import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/providers/category_providers.dart';
import '../../domain/year_review.dart';
import 'analytics_providers.dart';

/// 年度回顾正在看哪一年（V14 / P3-1）。
///
/// 默认今年。往回翻没有下限 —— 用户可能刚把三年的旧账导进来，
/// 也可能只是想看看去年。往前翻到今年为止：明年的回顾现在一定是空的，
/// 给一个能翻到空页面的按钮只会让人以为坏了。
class YearReviewYear extends Notifier<int> {
  @override
  int build() => DateTime.now().year;

  void shift(int delta) {
    final int next = state + delta;
    if (next > DateTime.now().year) return;
    state = next;
  }

  void reset() => state = DateTime.now().year;
}

final yearReviewYearProvider =
    NotifierProvider<YearReviewYear, int>(YearReviewYear.new);

/// 某一年的回顾。
///
/// 数据源是 [analyticsTransactionsProvider]：全盘流水，不跟视角。
/// 年度回顾回答的是「我这一年」，跟着项目视角走会得到一个残缺的年度。
final yearReviewProvider = FutureProvider<YearReview>((ref) async {
  final List<TransactionModel> rows =
      await ref.watch(analyticsTransactionsProvider.future);
  final int year = ref.watch(yearReviewYearProvider);
  final List<CategoryModel> categories =
      ref.watch(categoryListNotifierProvider).maybeWhen(
            data: (List<CategoryModel> list) => list,
            orElse: () => const <CategoryModel>[],
          );
  return YearReview.compute(
    rows,
    year: year,
    categoryNames: <String, String>{
      for (final CategoryModel c in categories) c.id: c.name,
    },
  );
});
