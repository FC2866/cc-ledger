import 'package:uuid/uuid.dart';

/// 数据库首次创建时预置的初始数据。
///
/// 只包含「结构上必需、且用户几乎不会改」的内容：
/// - 4 个常用资产账户
/// - 常用收支分类（含副业/摆摊场景分类，对应主文档 3.0 的注释示例）
///
/// 不预置任何交易流水，也不预置专项项目 —— 那是用户数据，不能凭空生成。
/// 金额一律用「分」：SeedAccount.balanceCents。

const _uuid = Uuid();

class SeedAccount {
  const SeedAccount(this.name, this.icon, this.balanceCents);
  final String name;
  final String icon;
  final int balanceCents;
}

class SeedCategory {
  const SeedCategory(this.name, this.type, this.icon, this.sortOrder);
  final String name;
  final String type;
  final String icon;
  final int sortOrder;
}

/// 默认账户：微信钱包、支付宝、招商银行、现金。
const List<SeedAccount> seedAccounts = <SeedAccount>[
  SeedAccount('微信钱包', 'wechat', 0),
  SeedAccount('支付宝', 'alipay', 0),
  SeedAccount('招商银行', 'bank', 0),
  SeedAccount('现金', 'cash', 0),
];

/// 默认分类：日常 8 项 + 副业 3 项 + 收入 4 项。
const List<SeedCategory> seedCategories = <SeedCategory>[
  // 支出 - 日常
  SeedCategory('餐饮', 'expense', 'restaurant', 10),
  SeedCategory('交通', 'expense', 'commute', 20),
  SeedCategory('购物', 'expense', 'shopping', 30),
  SeedCategory('居住', 'expense', 'home', 40),
  SeedCategory('娱乐', 'expense', 'entertainment', 50),
  SeedCategory('医疗', 'expense', 'medical', 60),
  SeedCategory('通讯', 'expense', 'phone', 70),
  SeedCategory('其他支出', 'expense', 'more', 90),
  // 支出 - 副业（主文档 3.0 注释里点名的场景）
  SeedCategory('进货/材料', 'expense', 'inventory', 80),
  SeedCategory('摊位费', 'expense', 'booth', 81),
  SeedCategory('运输/包装', 'expense', 'package', 82),
  // 收入
  SeedCategory('工资', 'income', 'salary', 10),
  SeedCategory('兼职收入', 'income', 'parttime', 20),
  SeedCategory('销售收入', 'income', 'sales', 30),
  SeedCategory('其他收入', 'income', 'more', 90),
];

/// 生成账户初始行的 Map 列表（id 由调用方生成，保证可测试/可注入）。
List<Map<String, Object?>> buildSeedAccountRows(
    {required int nowMs, String Function()? idGenerator}) {
  final gen = idGenerator ?? () => _uuid.v4();
  return seedAccounts
      .map((a) => <String, Object?>{
            'id': gen(),
            'name': a.name,
            'balance': a.balanceCents,
            'icon': a.icon,
            'is_active': 1,
            'created_at': nowMs,
          })
      .toList(growable: false);
}

/// 生成分类初始行的 Map 列表。
List<Map<String, Object?>> buildSeedCategoryRows(
    {String Function()? idGenerator}) {
  final gen = idGenerator ?? () => _uuid.v4();
  return seedCategories
      .map((c) => <String, Object?>{
            'id': gen(),
            'name': c.name,
            'type': c.type,
            'icon': c.icon,
            'sort_order': c.sortOrder,
          })
      .toList(growable: false);
}
