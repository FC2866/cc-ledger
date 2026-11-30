import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../transactions/domain/transaction_filter.dart';
import '../../transactions/presentation/providers/filter_providers.dart';
import '../../transactions/presentation/screens/transaction_list_screen.dart';
import '../domain/category_breakdown.dart';

/// 把构成图的一瓣翻译成「跳过去看哪几笔」。
///
/// 返回 null 表示这一瓣点了没地方去，调用方就不显示那个入口：
/// 1. `slice.key == null` —— 「未分类」没有 id，而 [TransactionFilter]
///    的 `categoryIds` 只能表达「属于这几个分类」，表达不了「不属于任何分类」；
/// 2. `slice.isOther` —— 合并出来的「其他 N 类」是好几类的并集，
///    跳过去只能带上其中一部分，条数会比图上写的少；
/// 3. 结果里没有窗口起止（空结果），拼不出时间条件。
///
/// 【为什么日期区间与 type 必须一起带】构成图算的是「某个窗口里的支出」。
/// 只带分类 id 跳过去会变成「全时段餐饮」—— 用户刚看到 ￥128，
/// 跳过去看见 ￥9,800，第一反应是数字错了，而不是「哦这是全时段」。
/// 时间也按左闭右开换算成闭区间：`end` 是下一段的起点，减 1 毫秒
/// 才是这个窗口的最后一笔（[TransactionFilter.endDate] 是闭区间）。
/// 把一瓣翻译成筛选条件；`null` 表示这一瓣没有去处（理由同上）。
///
/// 单独拆出来是为了能脱离 widget 直接测：跳转那一步（push 一个新页面）
/// 在测试里只能靠 pump 之后断言文本，而真正容易错的是这里拼出来的条件。
TransactionFilter? breakdownFilterOf(
  BreakdownResult result,
  BreakdownSlice slice,
) {
  final String? key = slice.key;
  final DateTime? start = result.start;
  final DateTime? end = result.end;
  if (key == null || key.isEmpty) return null;
  if (slice.isOther) return null;
  if (start == null || end == null) return null;
  return TransactionFilter(
    startDate: start.millisecondsSinceEpoch,
    endDate: end.millisecondsSinceEpoch - 1,
    type: result.type,
    categoryIds: <String>{key},
  );
}

VoidCallback? breakdownDrillOf(
  BuildContext context,
  WidgetRef ref,
  BreakdownResult result,
  BreakdownSlice slice,
) {
  final TransactionFilter? filter = breakdownFilterOf(result, slice);
  if (filter == null) return null;
  return () {
    ref.read(transactionFilterProvider.notifier).setFilter(filter);
    TransactionListScreen.push(context);
  };
}
