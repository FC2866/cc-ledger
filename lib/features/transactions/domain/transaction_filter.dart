import '../data/models/transaction_model.dart';

/// 流水多维筛选条件（指令 22）。
///
/// 设计成不可变值对象 + [copyWith]，因为筛选面板每次改动一个条件都要
/// 重新查一遍：值对象让 Riverpod 能靠 `==` 判断「条件没变就别重查」。
///
/// 金额区间用「分」，且 [minAmountCents] / [maxAmountCents] 是**闭区间**：
/// 用户输入「10 到 50」时，10.00 和 50.00 都该出现。
class TransactionFilter {
  const TransactionFilter({
    this.startDate,
    this.endDate,
    this.type,
    this.categoryIds = const <String>{},
    this.accountIds = const <String>{},
    this.projectIds = const <String>{},
    this.tagIds = const <String>{},
    this.minAmountCents,
    this.maxAmountCents,
    this.keyword,
    this.onlyPersonal = false,
    this.ids = const <String>{},
  });

  /// 起始日（当天 00:00 的毫秒时间戳），null = 不限。
  final int? startDate;

  /// 结束日（当天 23:59:59.999 的毫秒时间戳），null = 不限。
  final int? endDate;

  /// 收支类型，null = 全部。
  final TransactionType? type;

  /// 分类多选，空集合 = 不限。
  final Set<String> categoryIds;

  /// 账户多选（转账时命中转出或转入任一即算），空集合 = 不限。
  final Set<String> accountIds;

  /// 归属项目多选，空集合 = 不限。
  final Set<String> projectIds;

  /// 标签多选，空集合 = 不限。
  ///
  /// 【为什么到 V12 才加】复盘页的「支出排行」有标签维度，点一行最自然的
  /// 反应是「看看到底是哪几笔」。以前没有这一列，只能退回关键词匹配 ——
  /// 而 keyword 走的是「备注 OR 原始输入 OR 标签」三列模糊匹配，拿它跳过去
  /// 会顺带捞出备注里恰好含这个词的流水，条数和金额都对不上，比不跳更糟。
  ///
  /// 语义是「命中任一标签」，与 categoryIds / accountIds 一致。
  final Set<String> tagIds;

  /// 金额下限（含），null = 不限。
  final int? minAmountCents;

  /// 金额上限（含），null = 不限。
  final int? maxAmountCents;

  /// 关键词，匹配备注 / 原始输入 / 标签，null 或空白 = 不限。
  final String? keyword;

  /// 只看「个人日常」（project_id IS NULL）。
  ///
  /// 与 [projectIds] 互斥：勾了具体项目就不该再要「无归属」那批。
  final bool onlyPersonal;

  /// 限定到指定的这几笔（按 id）。空集合 = 不限。
  ///
  /// 【为什么需要这个维度（V22 L8）】CSV 导入完的那一刻，用户手里只有
  /// 「刚导了 12 笔」这句话，没有任何办法把刚进来的这 12 笔单独找出来核对。
  /// 按日期筛是猜的（同一分钟可能还有自己记的账），按关键词筛更猜不准。
  /// 唯一准确的口径就是「我写进去的那几个 id」。
  ///
  /// 它刻意**不进持久化**：这是一次性的定位条件，下次打开流水页还挂着
  /// 「只看这 12 笔」会让人以为账单丢了。
  final Set<String> ids;

  /// 是否一个条件都没设。空筛选时走最省事的查询路径。
  bool get isEmpty =>
      startDate == null &&
      endDate == null &&
      type == null &&
      categoryIds.isEmpty &&
      accountIds.isEmpty &&
      projectIds.isEmpty &&
      tagIds.isEmpty &&
      minAmountCents == null &&
      maxAmountCents == null &&
      (keyword == null || keyword!.trim().isEmpty) &&
      !onlyPersonal &&
      ids.isEmpty;

  /// 生效的条件个数。UI 上用来显示「3 个条件」。
  int get activeCount {
    var count = 0;
    if (startDate != null || endDate != null) count++;
    if (type != null) count++;
    if (categoryIds.isNotEmpty) count++;
    if (accountIds.isNotEmpty) count++;
    if (projectIds.isNotEmpty || onlyPersonal) count++;
    if (tagIds.isNotEmpty) count++;
    if (minAmountCents != null || maxAmountCents != null) count++;
    if (keyword != null && keyword!.trim().isNotEmpty) count++;
    if (ids.isNotEmpty) count++;
    return count;
  }

  String? get trimmedKeyword {
    final String? raw = keyword;
    if (raw == null) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// 条件摘要，形如「支出 · 餐饮等 2 个分类 · 本月 · 关键词「进货」」。
  ///
  /// [categoryNames] / [accountNames] / [projectNames] 由调用方从 provider 里取，
  /// 领域层不认识名字表，只认识 id。
  List<String> describe({
    required String? Function(String id) categoryName,
    required String? Function(String id) accountName,
    required String? Function(String id) projectName,
    String Function(int ms)? dateLabel,
  }) {
    final List<String> parts = <String>[];
    if (startDate != null || endDate != null) {
      final String start =
          startDate == null ? '最早' : (dateLabel?.call(startDate!) ?? '起点');
      final String end =
          endDate == null ? '至今' : (dateLabel?.call(endDate!) ?? '终点');
      parts.add(start + ' 至 ' + end);
    }
    if (type != null) {
      parts.add(switch (type!) {
        TransactionType.expense => '支出',
        TransactionType.income => '收入',
        TransactionType.transfer => '转账',
      });
    }
    if (categoryIds.isNotEmpty) {
      parts.add(_summarize(categoryIds, categoryName, '分类'));
    }
    if (accountIds.isNotEmpty) {
      parts.add(_summarize(accountIds, accountName, '账户'));
    }
    if (onlyPersonal) {
      parts.add('个人日常');
    } else if (projectIds.isNotEmpty) {
      parts.add(_summarize(projectIds, projectName, '项目'));
    }
    if (tagIds.isNotEmpty) {
      // 标签没有独立的字典表（它只是流水上的一列字符串），所以这里
      // 直接把标签本身当名字用 —— 传进来的 id 就是标签原文。
      parts.add(_summarize(tagIds, (String id) => id, '标签'));
    }
    if (minAmountCents != null || maxAmountCents != null) {
      final String low = minAmountCents == null ? '' : _yuan(minAmountCents!);
      final String high = maxAmountCents == null ? '' : _yuan(maxAmountCents!);
      parts.add('金额 ' +
          (low.isEmpty ? '≤' : low) +
          '~' +
          (high.isEmpty ? '不限' : high));
    }
    final String? kw = trimmedKeyword;
    if (kw != null) parts.add('关键词「' + kw + '」');
    if (ids.isNotEmpty) parts.add('本次导入的 ' + ids.length.toString() + ' 笔');
    return parts;
  }

  static String _summarize(
    Set<String> ids,
    String? Function(String id) nameOf,
    String unit,
  ) {
    final List<String> names = <String>[];
    for (final String id in ids) {
      final String? name = nameOf(id);
      if (name != null) names.add(name);
    }
    if (names.isEmpty) return unit + ' ' + ids.length.toString() + ' 个';
    if (names.length == 1) return names.first;
    return names.first + ' 等 ' + names.length.toString() + ' 个' + unit;
  }

  static String _yuan(int cents) {
    final int abs = cents.abs();
    final String sign = cents < 0 ? '-' : '';
    final int yuan = abs ~/ 100;
    final int rest = abs % 100;
    if (rest == 0) return sign + yuan.toString();
    return sign + yuan.toString() + '.' + rest.toString().padLeft(2, '0');
  }

  TransactionFilter copyWith({
    Object? startDate = _unset,
    Object? endDate = _unset,
    Object? type = _unset,
    Set<String>? categoryIds,
    Set<String>? accountIds,
    Set<String>? projectIds,
    Set<String>? tagIds,
    Object? minAmountCents = _unset,
    Object? maxAmountCents = _unset,
    Object? keyword = _unset,
    bool? onlyPersonal,
    Set<String>? ids,
  }) {
    return TransactionFilter(
      startDate:
          identical(startDate, _unset) ? this.startDate : startDate as int?,
      endDate: identical(endDate, _unset) ? this.endDate : endDate as int?,
      type: identical(type, _unset) ? this.type : type as TransactionType?,
      categoryIds: categoryIds ?? this.categoryIds,
      accountIds: accountIds ?? this.accountIds,
      projectIds: projectIds ?? this.projectIds,
      tagIds: tagIds ?? this.tagIds,
      minAmountCents: identical(minAmountCents, _unset)
          ? this.minAmountCents
          : minAmountCents as int?,
      maxAmountCents: identical(maxAmountCents, _unset)
          ? this.maxAmountCents
          : maxAmountCents as int?,
      keyword: identical(keyword, _unset) ? this.keyword : keyword as String?,
      onlyPersonal: onlyPersonal ?? this.onlyPersonal,
      ids: ids ?? this.ids,
    );
  }

  /// 清掉所有条件。
  TransactionFilter cleared() => const TransactionFilter();

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TransactionFilter &&
        other.startDate == startDate &&
        other.endDate == endDate &&
        other.type == type &&
        _sameSet(other.categoryIds, categoryIds) &&
        _sameSet(other.accountIds, accountIds) &&
        _sameSet(other.projectIds, projectIds) &&
        _sameSet(other.tagIds, tagIds) &&
        other.minAmountCents == minAmountCents &&
        other.maxAmountCents == maxAmountCents &&
        other.trimmedKeyword == trimmedKeyword &&
        other.onlyPersonal == onlyPersonal &&
        _sameSet(other.ids, ids);
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  @override
  int get hashCode => Object.hash(
        startDate,
        endDate,
        type,
        Object.hashAllUnordered(categoryIds),
        Object.hashAllUnordered(accountIds),
        Object.hashAllUnordered(projectIds),
        Object.hashAllUnordered(tagIds),
        minAmountCents,
        maxAmountCents,
        trimmedKeyword,
        onlyPersonal,
        Object.hashAllUnordered(ids),
      );
}

/// copyWith 的「显式传 null」哨兵。
///
/// 没有它，`copyWith(type: null)` 和「不改 type」无法区分 ——
/// 而筛选面板最常做的事恰恰是**取消**一个条件。
const Object _unset = Object();
