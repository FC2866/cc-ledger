import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/domain/net_worth.dart';

AccountModel _account({
  required String id,
  required int cents,
  AccountKind kind = AccountKind.asset,
  bool active = true,
}) {
  return AccountModel(
    id: id,
    name: id,
    balanceCents: cents,
    kind: kind,
    isActive: active,
    createdAt: 1,
  );
}

/// 净值（指令 22 一③）的契约。
///
/// 这块最容易错的地方不是加法，而是「信用卡欠款该加还是该减」：
/// 加错的话净值永远虚高，用户拿它判断「我还能不能撑过这个月」会出事。
void main() {
  group('NetWorth 净值拆分', () {
    test('没有账户时各项都是 0，且不算负数', () {
      final NetWorth worth = NetWorth.fromAccounts(const <AccountModel>[]);

      expect(worth.assetCents, 0);
      expect(worth.liabilityCents, 0);
      expect(worth.activeCents, 0);
      expect(worth.archivedCents, 0);
      expect(worth.totalCents, 0);
      expect(worth.isPositive, isTrue, reason: '0 元不该被标成「负数」');
      expect(worth.assetCount, 0);
      expect(worth.liabilityCount, 0);
    });

    test('信用卡欠款从净值里扣掉，不是当资产加上去', () {
      final NetWorth worth = NetWorth.fromAccounts(<AccountModel>[
        _account(id: 'saving', cents: 300000),
        _account(id: 'credit', cents: 300000, kind: AccountKind.liability),
      ]);

      expect(worth.assetCents, 300000);
      expect(worth.liabilityCents, 300000, reason: '欠款本身存正数，方向由 kind 决定');
      expect(worth.totalCents, 0, reason: '储蓄 3000 + 信用卡欠 3000 = 0，不是 6000');
      expect(worth.isPositive, isTrue);
      expect(worth.assetCount, 1);
      expect(worth.liabilityCount, 1);
    });

    test('欠款多于存款时净值为负', () {
      final NetWorth worth = NetWorth.fromAccounts(<AccountModel>[
        _account(id: 'saving', cents: 50000),
        _account(id: 'credit', cents: 120000, kind: AccountKind.liability),
      ]);

      expect(worth.totalCents, -70000);
      expect(worth.isPositive, isFalse);
    });

    test('停用账户计入资产总额，但不进「能动用」', () {
      final NetWorth worth = NetWorth.fromAccounts(<AccountModel>[
        _account(id: 'cash', cents: 10000),
        _account(id: 'old-bank', cents: 5000, active: false),
        _account(
            id: 'old-card',
            cents: 2000,
            kind: AccountKind.liability,
            active: false),
      ]);

      expect(worth.assetCents, 15000, reason: '停用的资产仍是「曾经的钱」');
      expect(worth.liabilityCents, 2000);
      expect(worth.activeCents, 10000, reason: '只有启用的账户算「现在能动用」');
      expect(worth.archivedCents, 3000, reason: '停用资产 50 − 停用欠款 20');
      expect(worth.totalCents, 13000);
    });

    test('停用账户也计数，避免「2 个启用账户」和实际列出的行对不上', () {
      final NetWorth worth = NetWorth.fromAccounts(<AccountModel>[
        _account(id: 'a', cents: 1),
        _account(id: 'b', cents: 1, active: false),
        _account(id: 'c', cents: 1, kind: AccountKind.liability, active: false),
      ]);

      expect(worth.assetCount, 2);
      expect(worth.liabilityCount, 1);
    });
  });
}
