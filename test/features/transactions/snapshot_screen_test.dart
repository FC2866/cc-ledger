import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/snapshot_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/data/snapshot_dao.dart';
import 'package:ledger/features/transactions/presentation/screens/snapshot_screen.dart';

/// 本地快照页（指令 22 四②）的交互契约。
///
/// 这一页是「我刚才手抖了」的救命入口，所以测的是三件事：
/// 空态能存一份、列表能看出内容多少、回滚必须先确认。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late SnapshotDao dao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    dao = SnapshotDao(database: database);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const SnapshotScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('还没有快照时给空态，并说明保留上限', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(
        find.byKey(const ValueKey<String>('snapshot-empty')), findsOneWidget);
    expect(find.textContaining('12'), findsWidgets, reason: '空态要写明最多保留几份');
  });

  testWidgets('点右上角存档真的存下来，列表里出现这张卡', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('snapshot-create')));
    await settle(tester);

    expect(await dao.count(), 1);
    expect(find.byKey(const ValueKey<String>('snapshot-body')), findsOneWidget);

    final List<SnapshotModel> list = await dao.list();
    expect(
      find.byKey(ValueKey<String>('snapshot-card-' + list.single.id)),
      findsOneWidget,
    );

    final Text meta = tester.widget<Text>(
      find.byKey(ValueKey<String>('snapshot-meta-' + list.single.id)),
    );
    expect(meta.data, contains('手动'));
    expect(meta.data, contains('条'));
    expect(meta.data, contains('KB'));
  });

  testWidgets('回滚要先过确认弹窗，取消就什么都不动', (WidgetTester tester) async {
    final SnapshotModel snapshot =
        await dao.create(reason: kSnapshotReasonManual);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('snapshot-restore-' + snapshot.id)),
    );
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('snapshot-restore-dialog')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey<String>('snapshot-restore-cancel')));
    await settle(tester);

    expect(await dao.count(), 1, reason: '取消不该产生回滚前自动存档');
  });

  testWidgets('确认回滚后会多出一份「回滚前自动存档」', (WidgetTester tester) async {
    final SnapshotModel snapshot =
        await dao.create(reason: kSnapshotReasonManual);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('snapshot-restore-' + snapshot.id)),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('snapshot-restore-ok')));
    await settle(tester);

    final List<SnapshotModel> list = await dao.list();
    expect(list.length, 2);
    expect(list.first.reason, kSnapshotReasonBeforeRollback);
  });

  testWidgets('删除也要确认，删完回到空态', (WidgetTester tester) async {
    final SnapshotModel snapshot =
        await dao.create(reason: kSnapshotReasonManual);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('snapshot-delete-' + snapshot.id)),
    );
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('snapshot-delete-dialog')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('snapshot-delete-ok')));
    await settle(tester);

    expect(await dao.count(), 0);
    expect(
        find.byKey(const ValueKey<String>('snapshot-empty')), findsOneWidget);
  });

  /// V5 三②：回滚前把「现在几笔 → 快照几笔」摆出来。
  ///
  /// 只写「会被替换」等于让人闭眼按确认：看不出这次回滚是找回 3 笔
  /// 还是丢掉 200 笔，两个方向的风险差着量级。
  testWidgets('确认弹窗里报出「现在几笔 → 快照几笔」', (WidgetTester tester) async {
    final TransactionDao txDao = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    for (int i = 0; i < 3; i++) {
      await txDao.insertTransaction(
        TransactionModel(
          id: 'tx-' + i.toString(),
          amountCents: 1000,
          type: TransactionType.expense,
          accountId: 'acc-a',
          date: i,
          createdAt: i,
          updatedAt: i,
        ),
      );
    }

    final SnapshotModel snapshot =
        await dao.create(reason: kSnapshotReasonManual);
    await txDao.insertTransaction(
      const TransactionModel(
        id: 'tx-late',
        amountCents: 500,
        type: TransactionType.expense,
        accountId: 'acc-a',
        date: 9,
        createdAt: 9,
        updatedAt: 9,
      ),
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('snapshot-restore-' + snapshot.id)),
    );
    await settle(tester);

    final Text diff = tester.widget<Text>(
      find.byKey(const ValueKey<String>('snapshot-restore-diff')),
    );
    expect(diff.data, contains('4 笔'));
    expect(diff.data, contains('3 笔'));
    expect(diff.data, contains('→'));
  });
}
