import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/domain/account_subtype.dart';

/// 账户子类型（V9 三）。
///
/// 这一层的核心契约只有一条：**subtype 不参与净值，只有 kind 参与**。
/// 一旦有人把「信用卡」当成负债去算净值，用户的总资产会凭空少一截，
/// 而他不会知道是自己选错了类型还是 App 算错了。
void main() {
  group('AccountSubtype', () {
    test('五个类型，值稳定（落库用 value，不能改名）', () {
      expect(AccountSubtype.values, hasLength(5));
      expect(
        AccountSubtype.values.map((AccountSubtype s) => s.value).toList(),
        <String>['cash', 'debit', 'credit', 'wallet', 'investment'],
      );
      expect(AccountSubtype.values.map((AccountSubtype s) => s.label).toList(),
          <String>['现金', '储蓄卡', '信用卡', '电子钱包', '投资']);
    });

    test('fromValue：已知值原样还原，未知值落 cash 不抛异常', () {
      expect(AccountSubtype.fromValue('credit'), AccountSubtype.credit);
      expect(AccountSubtype.fromValue('investment'), AccountSubtype.investment);
      expect(AccountSubtype.fromValue(null), AccountSubtype.cash);
      expect(AccountSubtype.fromValue(''), AccountSubtype.cash);
      expect(AccountSubtype.fromValue('信用卡'), AccountSubtype.cash);
    });

    test('只有信用卡用得上信用额度', () {
      expect(AccountSubtype.credit.usesCreditLimit, isTrue);
      for (final AccountSubtype s in AccountSubtype.values) {
        if (s == AccountSubtype.credit) continue;
        expect(s.usesCreditLimit, isFalse, reason: s.label + ' 不该有额度输入框');
      }
    });
  });

  group('AccountModel 与子类型', () {
    test('默认落现金、无额度', () {
      const AccountModel model = AccountModel(
        id: 'a',
        name: '现金',
        balanceCents: 0,
        createdAt: 1,
      );
      expect(model.subtype, AccountSubtype.cash);
      expect(model.creditLimitCents, 0);
      expect(model.hasCreditLimit, isFalse);
      expect(model.availableCreditCents, isNull);
    });

    test('信用卡的可用额度 = 额度 − 已欠（余额按约定仍是正数）', () {
      // 模型约定：负债类账户的 balanceCents 也是正数，表示「欠了多少」，
      // 取反只发生在净值口径（netContributionCents）里。
      const AccountModel card = AccountModel(
        id: 'a',
        name: '招行信用卡',
        balanceCents: 30000,
        kind: AccountKind.liability,
        subtype: AccountSubtype.credit,
        creditLimitCents: 2000000,
        createdAt: 1,
      );
      expect(card.hasCreditLimit, isTrue);
      expect(card.availableCreditCents, 1970000);
      // 净值口径只认 kind：负债把余额取反。
      expect(card.netContributionCents, -30000);
    });

    test('额度为 0 的信用卡不给可用额度（不显示 ￥0.00）', () {
      const AccountModel card = AccountModel(
        id: 'a',
        name: '信用卡',
        balanceCents: 0,
        kind: AccountKind.liability,
        subtype: AccountSubtype.credit,
        createdAt: 1,
      );
      expect(card.hasCreditLimit, isFalse);
      expect(card.availableCreditCents, isNull);
    });

    test('改 subtype 不影响净值', () {
      const AccountModel base = AccountModel(
        id: 'a',
        name: '招行',
        balanceCents: 100000,
        createdAt: 1,
      );
      final AccountModel asCredit =
          base.copyWith(subtype: AccountSubtype.credit);
      expect(asCredit.netContributionCents, base.netContributionCents);
      expect(asCredit.balanceCents, base.balanceCents);
      // 但 kind 变了净值就该翻。
      final AccountModel asLiability =
          base.copyWith(kind: AccountKind.liability);
      expect(asLiability.netContributionCents, -base.netContributionCents);
    });

    test('toMap 带上两列，fromMap 读得回来', () {
      const AccountModel model = AccountModel(
        id: 'a',
        name: '招行信用卡',
        balanceCents: 5000,
        kind: AccountKind.liability,
        subtype: AccountSubtype.credit,
        creditLimitCents: 500000,
        createdAt: 1,
      );
      final Map<String, Object?> map = model.toMap();
      expect(map['subtype'], 'credit');
      expect(map['credit_limit_cents'], 500000);

      final AccountModel back = AccountModel.fromMap(map);
      expect(back.subtype, AccountSubtype.credit);
      expect(back.creditLimitCents, 500000);
      expect(back.kind, AccountKind.liability);
    });

    test('fromMap 缺列（老库或备份）也能读：落默认值', () {
      final AccountModel back = AccountModel.fromMap(<String, Object?>{
        'id': 'a',
        'name': '老账户',
        'balance': 100,
        'created_at': 1,
      });
      expect(back.subtype, AccountSubtype.cash);
      expect(back.creditLimitCents, 0);
      expect(back.kind, AccountKind.asset);
    });
  });
}
