/// 账户子类型（V9 三）。
///
/// 【和 AccountKind 的分工】
/// - [AccountKind] 回答「这笔钱算资产还是算负债」，决定净值口径，参与算账；
/// - [AccountSubtype] 回答「这是个什么账户」，只决定界面怎么展示、哪些字段有意义。
///
/// 两者不重复：一张信用卡（subtype=credit）是负债（kind=liability），
/// 一个电子钱包（wallet）是资产（asset），但它们各自还需要自己的展示语义 ——
/// 信用卡要显示额度与可用额度，投资账户要提示「余额会波动」，
/// 现金账户不允许出现负数余额的错觉。只靠 kind 两个值去猜，猜一次错一次。
///
/// 【为什么不把 subtype 直接并进 kind 做成一维枚举】
/// 那样 credit 既是「负债」又是「信用卡」，净值计算就得在一张表里查「哪些
/// 值算负债」，每加一种新类型都要回去改净值代码 —— 分类与算账纠缠在一起，
/// 是这类模型最常见的腐烂起点。
enum AccountSubtype {
  cash('cash', '现金', 'cash'),
  debit('debit', '储蓄卡', 'bank'),
  credit('credit', '信用卡', 'card'),
  wallet('wallet', '电子钱包', 'wallet'),
  investment('investment', '投资', 'investment');

  const AccountSubtype(this.value, this.label, this.iconKey);

  /// 落库值，对应 DDL 的 CHECK(subtype IN (...))。
  final String value;

  /// 界面展示名。
  final String label;

  /// 默认图标键，对应 LedgerIcons.table 里的键名。
  final String iconKey;

  /// 未知值一律落成 [cash]。
  ///
  /// 不抛异常：老库、手工改过的库、将来降级回装的用户都可能带着
  /// 一个本版本不认识的 subtype 进来，为了一个图标把整个账户列表打挂
  /// 是最糟的处置。现金是唯一不带附加语义的中性值。
  static AccountSubtype fromValue(String? value) {
    return AccountSubtype.values.firstWhere(
      (AccountSubtype s) => s.value == value,
      orElse: () => AccountSubtype.cash,
    );
  }

  /// 是否与信用额度相关（只有信用卡显示「额度 / 可用」）。
  bool get usesCreditLimit => this == AccountSubtype.credit;
}
