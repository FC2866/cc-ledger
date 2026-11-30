import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 分类类型。与 DDL 的 CHECK(type IN ('expense','income')) 一一对应。
enum CategoryType {
  expense('expense'),
  income('income');

  const CategoryType(this.value);

  /// 数据库存储值。
  final String value;

  static CategoryType fromValue(String value) {
    return CategoryType.values.firstWhere(
      (t) => t.value == value,
      orElse: () => throw ArgumentError('未知分类类型: $value'),
    );
  }
}

/// 收支分类。对应 DDL 表 categories。
class CategoryModel {
  const CategoryModel({
    required this.id,
    required this.name,
    required this.type,
    this.icon,
    this.sortOrder = 0,
    this.isArchived = false,
  });

  final String id;
  final String name;
  final CategoryType type;
  final String? icon;
  final int sortOrder;

  /// 归档 = 从记账页的下拉里收起来，但历史流水还认得它。
  ///
  /// 不用删除实现这件事：删分类会把老流水的外键打断，用户翻到三个月前
  /// 那笔「餐饮」，分类栏会变成空白 —— 等于替他改了历史。
  final bool isArchived;

  factory CategoryModel.create({
    required String name,
    required CategoryType type,
    String? icon,
    int sortOrder = 0,
    String? id,
    bool isArchived = false,
  }) {
    return CategoryModel(
      id: id ?? _uuid.v4(),
      name: name,
      type: type,
      icon: icon,
      sortOrder: sortOrder,
      isArchived: isArchived,
    );
  }

  CategoryModel copyWith({
    String? name,
    CategoryType? type,
    String? icon,
    int? sortOrder,
    bool? isArchived,
  }) {
    return CategoryModel(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      icon: icon ?? this.icon,
      sortOrder: sortOrder ?? this.sortOrder,
      isArchived: isArchived ?? this.isArchived,
    );
  }

  factory CategoryModel.fromMap(Map<String, Object?> map) {
    return CategoryModel(
      id: map['id']! as String,
      name: map['name']! as String,
      type: CategoryType.fromValue(map['type']! as String),
      icon: map['icon'] as String?,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      // 老备份里没有这一列：缺省当成未归档，而不是抛错。
      isArchived: (map['is_archived'] as num?)?.toInt() == 1,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'type': type.value,
      'icon': icon,
      'sort_order': sortOrder,
      'is_archived': isArchived ? 1 : 0,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is CategoryModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'CategoryModel(id: $id, name: $name, type: ${type.value})';
}
