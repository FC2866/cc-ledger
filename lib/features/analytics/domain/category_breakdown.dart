import 'package:flutter/foundation.dart';

import '../../transactions/data/models/category_model.dart';
import '../../transactions/data/models/transaction_model.dart';

/// 构成图的时间尺度（V18）。
///
/// 【为什么是这四个】「这个月花在哪」和「这一年花在哪」是两个问题：
/// 前者用来调本月预算，后者用来判断「我是不是在某个类目上失控」。
/// 日与周补在前面，是因为记账的人常常想确认「今天这几笔都算什么」——
/// 那时按月看的饼图会被整整一个月的历史压平，占比全被房租吃掉。
enum BreakdownScale {
  day('day', '日'),
  week('week', '周'),
  month('month', '月'),
  year('year', '年');

  const BreakdownScale(this.value, this.label);

  final String value;
  final String label;

  static BreakdownScale fromValue(String? raw) {
    for (final BreakdownScale s in BreakdownScale.values) {
      if (s.value == raw) return s;
    }
    return BreakdownScale.month;
  }
}

/// 窗口起点（本地零点）。
///
/// 【为什么周从周一起】Dart 的 [DateTime.weekday] 里周一 = 1、周日 = 7，
/// 直接减 1 就落在周一。中文语境里「这周」默认也是周一到周日；
/// 按周日开头算的话，周一早上打开 App 会看到「本周」只有一天的数据。
DateTime breakdownWindowStart(DateTime anchor, BreakdownScale scale) {
  switch (scale) {
    case BreakdownScale.day:
      return DateTime(anchor.year, anchor.month, anchor.day);
    case BreakdownScale.week:
      return DateTime(
        anchor.year,
        anchor.month,
        anchor.day - (anchor.weekday - 1),
      );
    case BreakdownScale.month:
      return DateTime(anchor.year, anchor.month);
    case BreakdownScale.year:
      return DateTime(anchor.year);
  }
}

/// 窗口终点（本地零点，左闭右开）。
///
/// 左闭右开是全局约定：流水日期是毫秒戳，若终点写成「下月 1 日 23:59:59」
/// 就得靠毫秒去猜边界，而 [DateTime] 自己就能进位，少一次手工算术。
DateTime breakdownWindowEnd(DateTime start, BreakdownScale scale) {
  switch (scale) {
    case BreakdownScale.day:
      return DateTime(start.year, start.month, start.day + 1);
    case BreakdownScale.week:
      return DateTime(start.year, start.month, start.day + 7);
    case BreakdownScale.month:
      return DateTime(start.year, start.month + 1);
    case BreakdownScale.year:
      return DateTime(start.year + 1);
  }
}

const List<String> _weekdayNames = <String>[
  '一',
  '二',
  '三',
  '四',
  '五',
  '六',
  '日',
];

/// 窗口的中文标签，直接写在面板标题旁边。
///
/// 【为什么要写出来】日与周尺度下「这个月」这三个字不成立：
/// 同一张图可能说的是「12 月 3 日」或「12 月 1 日 – 12 月 7 日」。
/// 不写窗口，用户会拿一周的构成去和上个月的月度构成对比。
String breakdownWindowLabel(DateTime start, BreakdownScale scale) {
  switch (scale) {
    case BreakdownScale.day:
      return start.month.toString() +
          ' 月 ' +
          start.day.toString() +
          ' 日 · 周' +
          _weekdayNames[start.weekday - 1];
    case BreakdownScale.week:
      final DateTime last = DateTime(start.year, start.month, start.day + 6);
      return start.month.toString() +
          ' 月 ' +
          start.day.toString() +
          ' 日 – ' +
          last.month.toString() +
          ' 月 ' +
          last.day.toString() +
          ' 日';
    case BreakdownScale.month:
      return start.year.toString() + ' 年 ' + start.month.toString() + ' 月';
    case BreakdownScale.year:
      return start.year.toString() + ' 年';
  }
}

/// 把「月份视角 + 尺度」换算成构成图的锚点。
///
/// 【为什么不是简单地用今天】复盘页与首页都挂着月份步进器，用户在翻
/// 到 9 月的时候把尺度切成「日」，如果他看到的仍然是今天，那一步操作
/// 就白翻了 —— 屏幕上半部分说 9 月，下半部分说今天。
///
/// 【规则】日与周尺度在「当前月」时锚在今天（这才是「本周」的本意）；
/// 翻到历史月份时锚在那个月的最后一天 —— 往前翻的人想看的是那个月的
/// 结尾，而不是月初（月初那几天常常是空的，一点开就是一片空环）。
/// 月尺度直接用所选月份，年尺度取所选月份所在年。
DateTime breakdownAnchorFor(
  DateTime month, {
  required BreakdownScale scale,
  DateTime? now,
}) {
  final DateTime today = now ?? DateTime.now();
  final bool currentMonth =
      month.year == today.year && month.month == today.month;
  switch (scale) {
    case BreakdownScale.day:
    case BreakdownScale.week:
      if (currentMonth) return today;
      // DateTime(y, m + 1, 0) 是「下个月的第 0 天」，Dart 自动进位成当月最后一天。
      return DateTime(month.year, month.month + 1, 0);
    case BreakdownScale.month:
      return DateTime(month.year, month.month);
    case BreakdownScale.year:
      return DateTime(month.year);
  }
}

/// 构成图里的一瓣。
@immutable
class BreakdownSlice {
  const BreakdownSlice({
    required this.key,
    required this.label,
    required this.amountCents,
    required this.count,
    required this.share,
    this.iconKey,
    this.isOther = false,
  });

  /// 分组键。null 表示「未分类」或合并出来的「其他」。
  final String? key;

  final String label;

  /// 分类图标键，用来取颜色身份（见 CategoryTint）。
  final String? iconKey;

  final int amountCents;
  final int count;

  /// 占窗口内总额的比例 0.0 ~ 1.0。
  final double share;

  /// 是否是截断后合并出来的「其他」。
  final bool isOther;

  /// 稳定标识，给 key 与选中态用。
  String get id {
    if (isOther) return 'other';
    return key ?? 'none';
  }
}

/// 一次构成计算的结果。
@immutable
class BreakdownResult {
  const BreakdownResult({
    required this.slices,
    required this.totalCents,
    required this.count,
    required this.start,
    required this.end,
    required this.scale,
    required this.type,
  });

  static const BreakdownResult empty = BreakdownResult(
    slices: <BreakdownSlice>[],
    totalCents: 0,
    count: 0,
    start: null,
    end: null,
    scale: BreakdownScale.month,
    type: TransactionType.expense,
  );

  final List<BreakdownSlice> slices;
  final int totalCents;

  /// 窗口内的笔数（不是「几类」）。
  final int count;

  /// 窗口起止。空结果时为 null。
  final DateTime? start;
  final DateTime? end;

  final BreakdownScale scale;
  final TransactionType type;

  bool get isEmpty => totalCents <= 0 || slices.isEmpty;

  /// 窗口标签；空结果时退回「暂无」。
  String get windowLabel {
    final DateTime? s = start;
    if (s == null) return '暂无';
    return breakdownWindowLabel(s, scale);
  }
}

/// 构成聚合。
///
/// 纯函数：不读时钟、不碰数据库、不依赖 Flutter 的渲染层。
/// 「窗口算得对不对」「截断合并对不对」都可以在单元测试里穷举。
class BreakdownCalculator {
  const BreakdownCalculator._();

  /// 默认最多画几瓣。
  ///
  /// 【为什么是 6】环形图上超过 6 瓣，最小那几瓣会细到 1 度以下，
  /// 既看不见也点不中；图例超过 6 行则会把卡片撑成一屏。
  /// 多出来的合并成「其他」，占比仍然真实。
  static const int defaultMaxSlices = 6;

  /// 一瓣至少要占多少，才值得在环上画出来。
  ///
  /// 见 [compute] 里合并尾巴那段的注释：0.4% 的瓣在 18px 环带上是
  /// 0.2px 宽，画出来只是一块异色脏点。低于这个比例的合并进「其他」，
  /// 占比仍然真实，只是不在环上占位。
  static const double minimumSliceShare = 0.02;

  static BreakdownResult compute(
    List<TransactionModel> rows, {
    required DateTime anchor,
    required BreakdownScale scale,
    required TransactionType type,
    Map<String, CategoryModel> categories = const <String, CategoryModel>{},
    int maxSlices = defaultMaxSlices,
  }) {
    final DateTime start = breakdownWindowStart(anchor, scale);
    final DateTime end = breakdownWindowEnd(start, scale);
    final int startMs = start.millisecondsSinceEpoch;
    final int endMs = end.millisecondsSinceEpoch;

    final Map<String, int> amounts = <String, int>{};
    final Map<String, int> counts = <String, int>{};
    int total = 0;
    int count = 0;

    for (final TransactionModel t in rows) {
      // 转账不是收支：钱从左口袋到右口袋，计进任何一瓣都会把「花了多少」说多。
      if (t.type != type) continue;
      if (t.date < startMs || t.date >= endMs) continue;
      final String key = t.categoryId ?? '__none__';
      amounts[key] = (amounts[key] ?? 0) + t.amountCents;
      counts[key] = (counts[key] ?? 0) + 1;
      total += t.amountCents;
      count += 1;
    }

    if (total <= 0) {
      return BreakdownResult(
        slices: const <BreakdownSlice>[],
        totalCents: 0,
        count: count,
        start: start,
        end: end,
        scale: scale,
        type: type,
      );
    }

    final List<MapEntry<String, int>> sorted = amounts.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
        final int byAmount = b.value.compareTo(a.value);
        // 同额按 key 排：不排的话 Map 的迭代顺序会让同一份数据两次渲染
        // 出现两种配色顺序，截图脚本与测试都抓不稳。
        return byAmount != 0 ? byAmount : a.key.compareTo(b.key);
      });

    final List<MapEntry<String, int>> kept = <MapEntry<String, int>>[];
    int otherCents = 0;
    int otherCount = 0;
    final int limit = maxSlices < 2 ? 2 : maxSlices;
    for (int i = 0; i < sorted.length; i += 1) {
      final MapEntry<String, int> entry = sorted[i];
      if (sorted.length <= limit || i < limit - 1) {
        kept.add(entry);
        continue;
      }
      otherCents += entry.value;
      otherCount += counts[entry.key] ?? 0;
    }

    // 【V27 / B8】占比太小的尾巴也并进「其他」。
    //
    // 只按瓣数截断挡不住这个情况：一个月里 6 个分类，其中一个是
    // 0.4%（￥12 的地铁）。它留在图上，sweep 只有 0.025 弧度 —— 环带
    // 18px 粗时那一瓣只有 0.2px 宽，再被缝切掉 40%，剩下的是一根
    // 与相邻瓣几乎重叠的异色线。肉眼看到的不是「交通 0.4%」，是
    // 12 点方向有一块脏点，还会把旁边那一瓣的边界弄糊。
    //
    // 2% 是环带 18px 下还画得出一条 0.6px 弧的下限；低于它的量级，
    // 图例上一行「0.4% ￥12.00」已经说清了，环上不必再占位。
    // 例外：只剩一瓣时不动 —— 一整个月的支出全是交通，那它就该是整环。
    while (kept.length > 1 && kept.last.value / total < minimumSliceShare) {
      final MapEntry<String, int> dropped = kept.removeLast();
      otherCents += dropped.value;
      otherCount += counts[dropped.key] ?? 0;
    }

    final List<BreakdownSlice> slices = <BreakdownSlice>[];
    for (final MapEntry<String, int> entry in kept) {
      final String? key = entry.key == '__none__' ? null : entry.key;
      final CategoryModel? category = key == null ? null : categories[key];
      slices.add(
        BreakdownSlice(
          key: key,
          label: key == null ? '未分类' : (category?.name ?? '已删除分类'),
          iconKey: category?.icon,
          amountCents: entry.value,
          count: counts[entry.key] ?? 0,
          share: entry.value / total,
        ),
      );
    }
    if (otherCents > 0) {
      slices.add(
        BreakdownSlice(
          key: null,
          label: '其他 ' + (sorted.length - kept.length).toString() + ' 类',
          amountCents: otherCents,
          count: otherCount,
          share: otherCents / total,
          isOther: true,
        ),
      );
    }

    return BreakdownResult(
      slices: slices,
      totalCents: total,
      count: count,
      start: start,
      end: end,
      scale: scale,
      type: type,
    );
  }
}
