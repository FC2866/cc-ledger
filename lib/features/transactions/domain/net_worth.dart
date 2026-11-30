import '../../transactions/data/models/account_model.dart';

/// 账户净值拆分（指令 22）。
///
/// 为什么必须拆成三段而不是一个「总资产」：
/// - 信用卡欠 3000、储蓄卡有 3000，合起来是「0」而不是「6000」。
///   不拆就只能把负债当正资产加，净值永远虚高，用户据此做决定会出事。
/// - 停用 / 归档账户保留历史与统计，但不参与「手上还有多少钱」的直觉判断。
///   所以 [activeCents] 与 [archivedCents] 分开给，页面能同时说清两件事：
///   「现在能动用多少」和「全部资产（含已停用）是多少」。
class NetWorth {
  const NetWorth({
    required this.assetCents,
    required this.liabilityCents,
    required this.activeCents,
    required this.archivedCents,
    required this.assetCount,
    required this.liabilityCount,
  });

  /// 资产类账户余额合计（分，正数）。
  final int assetCents;

  /// 负债 / 信用类账户余额合计（分，正数：欠了多少）。
  final int liabilityCents;

  /// 启用中账户的净值（分）= 启用资产 − 启用负债。
  final int activeCents;

  /// 已停用账户的净值（分）。负数说明停用的全是欠款。
  final int archivedCents;

  final int assetCount;
  final int liabilityCount;

  /// 净值 = 资产 − 负债（含已停用账户）。
  int get totalCents => assetCents - liabilityCents;

  /// 净值（含停用）是否为正。
  bool get isPositive => totalCents >= 0;

  /// 从账户列表算净值。
  ///
  /// 停用账户的余额仍计入 [assetCents] / [liabilityCents]（它们是「曾经的钱」，
  /// 报表要能对得上历史），但只进 [archivedCents] 不进 [activeCents]。
  factory NetWorth.fromAccounts(List<AccountModel> accounts) {
    var asset = 0;
    var liability = 0;
    var active = 0;
    var archived = 0;
    var assetCount = 0;
    var liabilityCount = 0;

    for (final AccountModel account in accounts) {
      final bool isLiability = account.isLiability;
      if (isLiability) {
        liability += account.balanceCents;
        liabilityCount += 1;
      } else {
        asset += account.balanceCents;
        assetCount += 1;
      }
      if (account.isActive) {
        active += account.netContributionCents;
      } else {
        archived += account.netContributionCents;
      }
    }

    return NetWorth(
      assetCents: asset,
      liabilityCents: liability,
      activeCents: active,
      archivedCents: archived,
      assetCount: assetCount,
      liabilityCount: liabilityCount,
    );
  }

  static const NetWorth empty = NetWorth(
    assetCents: 0,
    liabilityCents: 0,
    activeCents: 0,
    archivedCents: 0,
    assetCount: 0,
    liabilityCount: 0,
  );

  @override
  String toString() =>
      'NetWorth(asset: $assetCents, liability: $liabilityCents, '
      'total: $totalCents, active: $activeCents, archived: $archivedCents)';
}
