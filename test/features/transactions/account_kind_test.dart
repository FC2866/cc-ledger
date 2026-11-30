import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/domain/net_worth.dart';

/// 账户性质（指令 22 一④）：资产 vs 负债。
///
/// 这条改动最容易被误解成「加个字段」，其实它改的是净资产的口径 ——
/// 信用卡刷掉的 3000 不是「余额 3000」，是「欠 3000」。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late AccountDao dao;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    dao = AccountDao(database: database);
  });

  tearDown(() async {
    await db.resetForTest();
  });

  test('新建账户默认是资产，老数据升级后语义不变', () async {
    final AccountModel created =
        AccountModel.create(name: '零钱', balance: 100, nowMs: 1000);
    expect(created.kind, AccountKind.asset);
    expect(created.isLiability, isFalse);
    expect(created.netContributionCents, 10000);
  });

  test('setKind 真的落库，重新读出来还是负债', () async {
    final AccountModel created =
        AccountModel.create(name: '信用卡', balance: 3000, nowMs: 1000);
    await dao.insert(created);

    await dao.setKind(created.id, AccountKind.liability);
    final AccountModel loaded =
        (await dao.getAll()).firstWhere((AccountModel a) => a.id == created.id);
    expect(loaded.kind, AccountKind.liability);
    expect(loaded.isLiability, isTrue);
    expect(loaded.netContributionCents, -300000, reason: '欠款从净资产里扣');
  });

  test('改性质不动余额：只改「怎么算」，不改「有多少」', () async {
    final AccountModel created =
        AccountModel.create(name: '花呗', balance: 500, nowMs: 1000);
    await dao.insert(created);
    await dao.setKind(created.id, AccountKind.liability);

    final AccountModel loaded =
        (await dao.getAll()).firstWhere((AccountModel a) => a.id == created.id);
    expect(loaded.balanceCents, 50000);
  });

  test('净资产口径：信用卡欠款把总资产拉下来', () async {
    await dao.insert(AccountModel.create(name: '储蓄', balance: 10000, nowMs: 1));
    await dao.insert(AccountModel.create(name: '信用卡', balance: 3000, nowMs: 2));
    final List<AccountModel> all = await dao.getAll();
    // 种子里另有 4 个余额 0 的账户，不影响结果。
    final AccountModel card =
        all.firstWhere((AccountModel a) => a.name == '信用卡');
    await dao.setKind(card.id, AccountKind.liability);

    final NetWorth worth = NetWorth.fromAccounts(await dao.getAll());
    expect(worth.assetCents, 1000000);
    expect(worth.liabilityCents, 300000);
    expect(worth.totalCents, 700000);
    expect(worth.isPositive, isTrue);
  });

  test('停用的负债账户仍计入负债，只是不算活跃', () async {
    final AccountModel card =
        AccountModel.create(name: '旧信用卡', balance: 800, nowMs: 1);
    await dao.insert(card);
    await dao.setKind(card.id, AccountKind.liability);
    await dao.setActive(card.id, false);

    final NetWorth worth = NetWorth.fromAccounts(await dao.getAll());
    expect(worth.liabilityCents, 80000);
    expect(worth.archivedCents, -80000);
    expect(worth.activeCents, 0);
  });
}
