import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/presentation/widgets/asset_snapshot_card.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/domain/account_subtype.dart';

/// V20 / I2：复盘页的资产快照。
///
/// 这一段存在的意义是回答「翻到这里的人心里的第二个问题」——趋势、构成、
/// 排行都在说「这段时间进出多少」（流量），可「我到底还剩多少」（存量）
/// 以前整页没有一处回答。所以这里守三件事：
/// 1. 净值是资产减负债，负债会计正数进「欠款」那一格；
/// 2. 账户表还没读出来时给占位，不画一个假的 0；
/// 3. 本期结余跟着页头的月 / 年口径走，符号是信息本身。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap(Widget child) => ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: child),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> seedAccounts() async {
    // DDL 建库时已灌了 4 个种子账户；这一段验的是加总口径，
    // 留着自己不认识的余额就永远对不上，所以先清干净。
    await database.delete('accounts');
    final AccountDao accounts = AccountDao(database: database);
    await accounts.insert(AccountModel.create(
      name: '储蓄卡',
      balance: 5000,
      kind: AccountKind.asset,
      subtype: AccountSubtype.debit,
    ));
    await accounts.insert(AccountModel.create(
      name: '微信钱包',
      balance: 800,
      kind: AccountKind.asset,
      subtype: AccountSubtype.cash,
    ));
    await accounts.insert(AccountModel.create(
      name: '招商信用卡',
      balance: 1200,
      kind: AccountKind.liability,
      subtype: AccountSubtype.credit,
      creditLimitCents: 2000000,
    ));
  }

  const MonthPoint thisMonth = MonthPoint(
    year: 2026,
    month: 12,
    incomeCents: 900000,
    expenseCents: 700000,
    count: 12,
  );

  testWidgets('净值 = 资产 − 负债，欠款单独一格', (WidgetTester tester) async {
    await seedAccounts();
    await tester.pumpWidget(wrap(const AssetSnapshotCard(
      period: thisMonth,
      periodLabel: '本月',
    )));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('analytics-asset-card')),
      findsOneWidget,
    );
    // 资产 5800 − 负债 1200 = 4600。Money.formatCents 不加千分位 ——
    // 三位一撇在 8 号字的小格里只增加噪声，卡片本身已经把单位说清了。
    expect(find.text('￥4600.00'), findsOneWidget, reason: '净值要扣掉欠款');
    expect(find.text('￥5800.00'), findsOneWidget, reason: '资产格');
    expect(find.text('￥1200.00'), findsOneWidget, reason: '负债格');
    // +2000 的本期结余
    expect(find.text('+￥2000.00'), findsOneWidget);
    expect(find.text('2 个账户 · 1 个欠款'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('还没算出来时给占位，不画假 0', (WidgetTester tester) async {
    await seedAccounts();
    await tester.pumpWidget(wrap(const AssetSnapshotCard(
      period: null,
      periodLabel: '本月',
    )));
    await settle(tester);

    // 账户表读到了，所以净值本身有数；只有「本期结余」那一格在等。
    expect(find.text('本月结余'), findsOneWidget);
    expect(find.text('--'), findsOneWidget, reason: '只有结余那格留白');
    expect(find.text('+￥0.00'), findsNothing, reason: '0 是「一无所有」，不是「还没来」');
    expect(find.text('+￥2000.00'), findsNothing, reason: '周期没算完就不能画数');
  });

  testWidgets('年口径下标题跟着变，结余是整年', (WidgetTester tester) async {
    await seedAccounts();
    await tester.pumpWidget(wrap(const AssetSnapshotCard(
      period: MonthPoint(
        year: 2026,
        month: 1,
        incomeCents: 1200000,
        expenseCents: 1500000,
        count: 40,
      ),
      periodLabel: '2026 年',
    )));
    await settle(tester);

    expect(find.text('2026 年结余'), findsOneWidget);
    // 负号是 U+2212（真减号），MoneyText 统一这么拼。
    expect(find.text('−￥3000.00'), findsOneWidget, reason: '支出大于收入要带负号');
  });
}
