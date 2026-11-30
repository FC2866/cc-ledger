import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 月度总预算。对应 DDL 表 budget_months。
///
/// 【为什么主键是 month 而不是 id】一个月只该有一个总预算。用 'YYYY-MM'
/// 当主键，数据库层面就不可能存在「十一月两个预算」这种状态 —— 而
/// 「查询时 ORDER BY created_at DESC LIMIT 1」在并发写入下会留下两行，
/// 然后「这个月预算多少」变成一个不确定的问题。
class BudgetMonthModel {
  const BudgetMonthModel({
    required this.month,
    required this.limitCents,
    required this.createdAt,
    required this.updatedAt,
  });

  /// 'YYYY-MM'。
  final String month;

  /// 预算上限，单位分。0 = 这个月不设预算（等价于取消）。
  final int limitCents;

  final int createdAt;
  final int updatedAt;

  /// 本月是否真的设了预算。0 与「没设过」在语义上等价，不区分 NULL。
  bool get isSet => limitCents > 0;

  /// 把一个月的时间点折成主键。本地时区 —— 预算跟着用户手机上的「这个月」走，
  /// 用 UTC 会让每月最后一天晚上八点之后的记账落到下个月。
  static String monthKeyOf(DateTime month) {
    final String m = month.month.toString().padLeft(2, '0');
    return '${month.year}-$m';
  }

  /// 主键还原成年月（只用于展示，日固定 1 号）。
  static DateTime parseMonthKey(String key) {
    final List<String> parts = key.split('-');
    if (parts.length != 2) {
      throw ArgumentError.value(key, 'key', '月份主键必须是 YYYY-MM');
    }
    return DateTime(int.parse(parts[0]), int.parse(parts[1]));
  }

  factory BudgetMonthModel.create({
    required String month,
    required int limitCents,
    int? nowMs,
  }) {
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return BudgetMonthModel(
      month: month,
      limitCents: limitCents,
      createdAt: now,
      updatedAt: now,
    );
  }

  BudgetMonthModel copyWith({int? limitCents, int? updatedAt}) {
    return BudgetMonthModel(
      month: month,
      limitCents: limitCents ?? this.limitCents,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory BudgetMonthModel.fromMap(Map<String, Object?> map) {
    return BudgetMonthModel(
      month: map['month']! as String,
      limitCents: (map['limit_cents'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (map['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'month': month,
      'limit_cents': limitCents,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }
}

/// 分类预算。对应 DDL 表 category_budgets。
///
/// (month, category_id) 唯一：同一个月同一个分类只该有一个上限。
class CategoryBudgetModel {
  const CategoryBudgetModel({
    required this.id,
    required this.month,
    required this.categoryId,
    required this.limitCents,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String month;
  final String categoryId;
  final int limitCents;
  final int createdAt;
  final int updatedAt;

  factory CategoryBudgetModel.create({
    required String month,
    required String categoryId,
    required int limitCents,
    int? nowMs,
    String? id,
  }) {
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return CategoryBudgetModel(
      id: id ?? _uuid.v4(),
      month: month,
      categoryId: categoryId,
      limitCents: limitCents,
      createdAt: now,
      updatedAt: now,
    );
  }

  factory CategoryBudgetModel.fromMap(Map<String, Object?> map) {
    return CategoryBudgetModel(
      id: map['id']! as String,
      month: map['month']! as String,
      categoryId: map['category_id']! as String,
      limitCents: (map['limit_cents'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (map['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'month': month,
      'category_id': categoryId,
      'limit_cents': limitCents,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }
}
