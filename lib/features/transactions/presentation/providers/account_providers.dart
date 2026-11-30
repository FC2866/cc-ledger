import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/account_dao.dart';
import '../../data/models/account_model.dart';
import '../../domain/account_subtype.dart';

/// 资产账户列表（含实时余额）。
///
/// 自己不写库，只 watch `ledgerRevisionProvider`：任何记账/删账成功后
/// 版本号 +1，这里自动重查，余额永远跟流水一致。
class AccountListNotifier extends AsyncNotifier<List<AccountModel>> {
  @override
  Future<List<AccountModel>> build() async {
    ref.watch(ledgerRevisionProvider);
    return ref.watch(accountDaoProvider).getAll();
  }

  /// 手动平账：对齐到用户输入的真实余额，并生成一条调整流水。
  ///
  /// **这是唯一的「改余额」入口**。旧的 correctBalance 直接 UPDATE 余额、
  /// 不留流水，等于让账本凭空变钱，已删除。
  Future<ReconcileResult> reconcile({
    required String accountId,
    required int actualBalanceCents,
    String? categoryId,
  }) async {
    final ReconcileResult result =
        await ref.read(accountDaoProvider).reconcileBalance(
              accountId: accountId,
              actualBalanceCents: actualBalanceCents,
              categoryId: categoryId,
            );
    if (result.changed) {
      ref.read(ledgerRevisionProvider.notifier).bump();
    }
    return result;
  }

  /// 改名称与图标。
  Future<void> updateProfile(
    String accountId, {
    required String name,
    String? icon,
  }) async {
    await ref
        .read(accountDaoProvider)
        .updateProfile(accountId, name: name, icon: icon);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 改账户性质（资产 / 负债·信用）。
  ///
  /// 只动 kind 一列，余额与历史流水一概不碰 —— 性质是「怎么解释这个余额」，
  /// 不是「余额是多少」。
  Future<void> setKind(String accountId, AccountKind kind) async {
    await ref.read(accountDaoProvider).setKind(accountId, kind);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 改账户子类型（现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资）。
  ///
  /// 与 [setKind] 分开：改子类型不动净值口径，只改展示与哪些字段有意义。
  Future<void> setSubtype(String accountId, AccountSubtype subtype) async {
    await ref.read(accountDaoProvider).setSubtype(accountId, subtype);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 改信用额度。0 表示不设。
  Future<void> setCreditLimit(String accountId, int limitCents) async {
    await ref.read(accountDaoProvider).setCreditLimit(accountId, limitCents);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 一次改多项账户属性，**只 bump 一次**。
  ///
  /// 【为什么必须合并】bump 会让 [ledgerRevisionProvider] 变，而本 Notifier
  /// 在 build 里 watch 了它 —— 依赖一变，Riverpod 就禁止再用 ref，直到重建。
  /// 于是「先改名再改性质再改额度」的写法在第二句就炸：
  /// Cannot use ref functions after the dependency of a provider changed
  /// but before the provider rebuilt。用户看到的是「保存失败」。
  ///
  /// 传 null 表示这一项不改。
  ///
  /// 【V22 起改为一次原子提交 + 一条账户日志】旧写法逐列调 DAO，中途失败会
  /// 留下半个账户，日志也只能记成残缺版本。现在整件事交给
  /// [AccountDao.applyEdit]：一条事务里 UPDATE 全列再 INSERT 一条
  /// accountEdit 日志，字段没变时连 UPDATE 都不做（返回 unchanged）。
  ///
  /// bump 仍然是最后一步、只 bump 一次 —— 理由同上，见上面的注释。
  Future<void> updateAccount({
    required String accountId,
    required String name,
    String? icon,
    AccountKind? kind,
    AccountSubtype? subtype,
    int? creditLimitCents,
    int? billDay,
    int? dueDay,
    bool? isActive,
  }) async {
    final AccountDao dao = ref.read(accountDaoProvider);
    final AccountEditOutcome outcome = await dao.applyEdit(
      accountId: accountId,
      name: name,
      icon: icon,
      kind: kind,
      subtype: subtype,
      creditLimitCents: creditLimitCents,
      billDay: billDay,
      dueDay: dueDay,
      isActive: isActive,
    );
    if (!outcome.changed) {
      // 什么都没改：不 bump，避免整页重查一遍只为了证明没变化。
      return;
    }
    // 最后一步：从这里往后本 Notifier 会重建，不能再碰 ref。
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 新建账户。
  Future<void> addAccount(AccountModel account) async {
    await ref.read(accountDaoProvider).insert(account);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 启用/停用账户。
  Future<void> setActive(String accountId, bool active) async {
    await ref.read(accountDaoProvider).setActive(accountId, active);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  /// 删除账户。有流水时抛 [StateError]，调用方据此提示改用停用。
  Future<bool> deleteAccount(String accountId) async {
    final bool removed =
        await ref.read(accountDaoProvider).deleteIfUnused(accountId);
    if (removed) {
      ref.read(ledgerRevisionProvider.notifier).bump();
    }
    return removed;
  }
}

final accountListNotifierProvider =
    AsyncNotifierProvider<AccountListNotifier, List<AccountModel>>(
  AccountListNotifier.new,
);
