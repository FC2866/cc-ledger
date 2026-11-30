import 'package:flutter/foundation.dart';

import '../../transactions/data/models/transaction_model.dart';

/// 排行的切分维度（V9 一）。
///
/// 【为什么不叫「分类排行」了】用户想知道的不止「钱花在哪几类」，
/// 还有「花在哪个项目上」「从哪个账户出去的」「哪类标签最费钱」。
/// 这四个问题共用同一套「按金额降序 + 占比条」的视觉，只是分组键不同。
///
/// 【口径统一】四个维度都只统计**支出**，都排除转账 —— 转账是钱从左口袋
/// 到右口袋，计进任何一个维度都会把「花了多少」说多。
enum RankingDimension {
  category('category', '分类', '按消费类别分'),
  project('project', '项目', '按归属的副业 / 专项分'),
  account('account', '账户', '按钱从哪个账户出去分'),
  tag('tag', '标签', '按流水上挂的标签分');

  const RankingDimension(this.value, this.label, this.hint);

  final String value;
  final String label;
  final String hint;

  static RankingDimension fromValue(String? raw) {
    for (final RankingDimension d in RankingDimension.values) {
      if (d.value == raw) return d;
    }
    return RankingDimension.category;
  }

  /// 标签维度是否会把一笔流水重复计入多个分组。
  ///
  /// 一笔支出可能同时挂「进货」和「摊位」两个标签，两个标签都该认领这笔钱；
  /// 于是各标签合计之和会超过当月总支出。这不是 bug，是标签的语义，
  /// 界面上必须写一句，否则用户会以为数字算错了。
  bool get doubleCounts => this == RankingDimension.tag;
}

/// 排行里的一行。
@immutable
class RankSlice {
  const RankSlice({
    required this.key,
    required this.label,
    required this.amountCents,
    required this.count,
    required this.share,
    this.iconKey,
  });

  /// 分组键。null 表示「没归到这个维度上」（未分类 / 未归属 / 无标签）。
  final String? key;

  /// 展示名。由调用方用字典补；查不到时用维度对应的兜底文案。
  final String label;

  /// 分类 / 账户的图标键，其他维度为 null。
  final String? iconKey;

  final int amountCents;

  /// 涉及笔数。标签维度下一笔多标签会分别计入各自的笔数。
  final int count;

  /// 占当月总支出的比例 0.0 ~ 1.0（标签维度可能使各项之和 > 1）。
  final double share;

  /// 用于测试与 key 的稳定标识。
  String get id => key ?? 'none';
}

/// 排行聚合。
///
/// 纯函数：不读时钟、不碰数据库、不依赖 Flutter。名字由 [labelOf] 注入，
/// 这样「分组算得对不对」可以在单元测试里穷举，不必挂 Widget。
class RankingCalculator {
  const RankingCalculator._();

  /// [month] 与 [year] 二选一：复盘页左上角切到「年」时传 [year]，
  /// 窗口就是那一整年。两个参数都留成可选，是为了让「按月排行」这个
  /// 更常见的调用点不必写多余的 null。
  static List<RankSlice> rank(
    List<TransactionModel> transactions, {
    DateTime? month,
    int? year,
    required RankingDimension dimension,
    String Function(String? key)? labelOf,
    String? Function(String? key)? iconKeyOf,
  }) {
    final DateTime windowStart =
        year != null ? DateTime(year) : DateTime(month!.year, month.month);
    final int startMs = windowStart.millisecondsSinceEpoch;
    final int endMs = year != null
        ? DateTime(year + 1).millisecondsSinceEpoch
        : DateTime(windowStart.year, windowStart.month + 1)
            .millisecondsSinceEpoch;

    // 分母：当月全部支出（不含转账）。share 一律按它算，
    // 这样切维度时占比条的长度是可比的。
    var total = 0;
    final Map<String?, int> sums = <String?, int>{};
    final Map<String?, int> counts = <String?, int>{};

    for (final TransactionModel tx in transactions) {
      if (tx.type != TransactionType.expense) continue;
      if (tx.date < startMs || tx.date >= endMs) continue;
      total += tx.amountCents;

      if (dimension == RankingDimension.tag) {
        if (tx.tags.isEmpty) {
          sums[null] = (sums[null] ?? 0) + tx.amountCents;
          counts[null] = (counts[null] ?? 0) + 1;
        } else {
          for (final String tag in tx.tags) {
            sums[tag] = (sums[tag] ?? 0) + tx.amountCents;
            counts[tag] = (counts[tag] ?? 0) + 1;
          }
        }
        continue;
      }

      final String? key = switch (dimension) {
        RankingDimension.category => tx.categoryId,
        RankingDimension.project => tx.projectId,
        RankingDimension.account => tx.accountId,
        RankingDimension.tag => null,
      };
      sums[key] = (sums[key] ?? 0) + tx.amountCents;
      counts[key] = (counts[key] ?? 0) + 1;
    }

    if (total == 0) return const <RankSlice>[];

    final String Function(String?) resolve =
        labelOf ?? _defaultLabel(dimension);
    final List<RankSlice> slices = <RankSlice>[
      for (final MapEntry<String?, int> e in sums.entries)
        RankSlice(
          key: e.key,
          label: resolve(e.key),
          iconKey: iconKeyOf?.call(e.key),
          amountCents: e.value,
          count: counts[e.key] ?? 0,
          share: e.value / total,
        ),
    ];

    // 金额降序；同额时按 key 排，保证测试与截图稳定（Map 迭代序不可依赖）。
    slices.sort((RankSlice a, RankSlice b) {
      final int byAmount = b.amountCents.compareTo(a.amountCents);
      if (byAmount != 0) return byAmount;
      return (a.key ?? '').compareTo(b.key ?? '');
    });
    return slices;
  }

  static String Function(String?) _defaultLabel(RankingDimension dimension) {
    final String fallback = switch (dimension) {
      RankingDimension.category => '未分类',
      RankingDimension.project => '未归属',
      RankingDimension.account => '无账户',
      RankingDimension.tag => '无标签',
    };
    return (String? key) => key ?? fallback;
  }
}
