import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';
import '../../domain/account_subtype.dart';

const _uuid = Uuid();

/// 账户性质。对应 DDL 的 CHECK(kind IN ('asset','liability'))。
///
/// 分成这两类的唯一目的是**净值**：信用卡欠款是「钱还得出去」，
/// 把它和储蓄卡余额一起加总，净值永远虚高。所以负债类账户的余额
/// 在净值里按负数计入（见 [netContributionCents]），余额本身仍是正数。
enum AccountKind {
  asset('asset', '资产'),
  liability('liability', '负债 / 信用');

  const AccountKind(this.value, this.label);

  final String value;
  final String label;

  static AccountKind fromValue(String? value) {
    return AccountKind.values.firstWhere(
      (AccountKind k) => k.value == value,
      orElse: () => AccountKind.asset,
    );
  }
}

/// 资产账户。对应 DDL 表 accounts。
///
/// 金额双轨制：
/// - [balanceCents] 是唯一真相，单位「分」，直接对应 DB 的 INTEGER 列。
/// - [balance] 是给 UI 用的「元」，只读派生值，不参与存储。
///
/// 之所以不直接存 double：REAL 累加会漂，余额和明细对不上账。
class AccountModel {
  const AccountModel({
    required this.id,
    required this.name,
    required this.balanceCents,
    this.icon,
    this.isActive = true,
    this.kind = AccountKind.asset,
    this.subtype = AccountSubtype.cash,
    this.creditLimitCents = 0,
    this.billDay = 0,
    this.dueDay = 0,
    required this.createdAt,
  });

  final String id;
  final String name;

  /// 余额，单位：分。负债类账户这里也是正数（欠了多少），不是负数。
  final int balanceCents;
  final String? icon;
  final bool isActive;

  /// 资产 / 负债信用。默认资产，旧库升级后全部落成资产。
  final AccountKind kind;

  /// 现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资（v7）。
  ///
  /// 与 [kind] 正交：subtype 只影响展示与哪些字段有意义，不参与净值计算。
  final AccountSubtype subtype;

  /// 信用额度，单位：分。0 表示不设。
  ///
  /// **不计入净值**：额度是「还能刷多少」的上限，不是已经拥有的钱。
  /// 把它当成资产加进净值，是最经典的那种「我有一百万」的错觉。
  final int creditLimitCents;

  /// 账单日（每月几号出账），0 = 没设。
  ///
  /// 【只对信用卡有意义】和 [creditLimitCents] 一样只影响展示：
  /// 账单日不参与净值、不参与余额、不参与可用额度。它回答的是
  /// 「这一笔刷下去，算在哪一期账单上」—— 那是银行的口径，
  /// 不是账本的口径，所以这里只做表达，不重算任何数字。
  ///
  /// 取值 1~28。上限是 28 而不是 31：二月没有 30/31 号，
  /// 允许 31 就等于每年有两次「这个月没有账单日」，展示层到处要兜底。
  final int billDay;

  /// 还款日（每月几号要还），0 = 没设。取值规则同 [billDay]。
  final int dueDay;

  final int createdAt;

  /// 余额，单位：元。展示用。
  double get balance => Money.toYuan(balanceCents);

  /// 余额展示字符串，固定两位小数。
  String get balanceText => Money.formatCents(balanceCents);

  bool get isLiability => kind == AccountKind.liability;

  /// 该账户对「净值」的贡献：资产 +余额，负债 −余额。
  ///
  /// 只认 [kind]，**不认 [subtype]**：用户把一张信用卡记成资产时，
  /// 净值必须跟着他的选择走，而不是跟着子类型走。
  int get netContributionCents => isLiability ? -balanceCents : balanceCents;

  /// 信用卡的可用额度 = 额度 − 已欠。未设额度或非信用卡返回 null。
  ///
  /// 允许为负：欠款超过额度在现实中很常见（超限费、临时提额），
  /// 夹到 0 会让「我已经超了 300」这件事消失。
  int? get availableCreditCents {
    if (!subtype.usesCreditLimit || creditLimitCents <= 0) return null;
    return creditLimitCents - balanceCents;
  }

  /// 是否设了信用额度（决定界面要不要多显示一行）。
  bool get hasCreditLimit => subtype.usesCreditLimit && creditLimitCents > 0;

  /// 是否设了账单周期（决定账户卡要不要多显示一行「账单日 / 还款日」）。
  bool get hasBillingCycle =>
      subtype.usesCreditLimit && (billDay > 0 || dueDay > 0);

  /// 构造时用「元」入参的便捷工厂（UI 输入框拿到的是元）。
  factory AccountModel.create({
    required String name,
    double balance = 0,
    String? icon,
    bool isActive = true,
    AccountKind kind = AccountKind.asset,
    AccountSubtype subtype = AccountSubtype.cash,
    int creditLimitCents = 0,
    int billDay = 0,
    int dueDay = 0,
    String? id,
    int? nowMs,
  }) {
    return AccountModel(
      id: id ?? _uuid.v4(),
      name: name,
      balanceCents: Money.fromYuan(balance),
      icon: icon,
      isActive: isActive,
      kind: kind,
      subtype: subtype,
      creditLimitCents: creditLimitCents,
      billDay: billDay,
      dueDay: dueDay,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory AccountModel.fromMap(Map<String, Object?> map) {
    return AccountModel(
      id: map['id']! as String,
      name: map['name']! as String,
      // 用 num 中转：SQLite 可能把 0 返回成 int，旧库也可能返回 double。
      balanceCents: (map['balance'] as num?)?.toInt() ?? 0,
      icon: map['icon'] as String?,
      isActive: ((map['is_active'] as num?)?.toInt() ?? 1) == 1,
      kind: AccountKind.fromValue(map['kind'] as String?),
      subtype: AccountSubtype.fromValue(map['subtype'] as String?),
      creditLimitCents: (map['credit_limit_cents'] as num?)?.toInt() ?? 0,
      // v8 之前的库里没有这两列，读出来是 null —— 落成 0 = 没设。
      billDay: (map['bill_day'] as num?)?.toInt() ?? 0,
      dueDay: (map['due_day'] as num?)?.toInt() ?? 0,
      createdAt: (map['created_at'] as num).toInt(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'balance': balanceCents,
      'icon': icon,
      'is_active': isActive ? 1 : 0,
      'kind': kind.value,
      'created_at': createdAt,
      'subtype': subtype.value,
      'credit_limit_cents': creditLimitCents,
      'bill_day': billDay,
      'due_day': dueDay,
    };
  }

  AccountModel copyWith({
    String? name,
    int? balanceCents,
    String? icon,
    bool? isActive,
    AccountKind? kind,
    AccountSubtype? subtype,
    int? creditLimitCents,
    int? billDay,
    int? dueDay,
  }) {
    return AccountModel(
      id: id,
      name: name ?? this.name,
      balanceCents: balanceCents ?? this.balanceCents,
      icon: icon ?? this.icon,
      isActive: isActive ?? this.isActive,
      kind: kind ?? this.kind,
      subtype: subtype ?? this.subtype,
      creditLimitCents: creditLimitCents ?? this.creditLimitCents,
      billDay: billDay ?? this.billDay,
      dueDay: dueDay ?? this.dueDay,
      createdAt: createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is AccountModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'AccountModel(id: $id, name: $name, balance: $balanceText, '
      'active: $isActive, kind: ${kind.value}, subtype: ${subtype.value}, '
      'creditLimit: $creditLimitCents, billDay: $billDay, dueDay: $dueDay)';
}
