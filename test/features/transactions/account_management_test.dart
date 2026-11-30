import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/screens/account_list_screen.dart';

/// 指令 11：资产账户管理。
///
/// 这里守的是三条账本不变量：
/// 1. 平账必须留下 system_adjustment 流水（余额不能凭空变）；
/// 2. 有历史流水的账户不能被物理删除；
/// 3. 平账后 UI 上的余额立刻刷新。
void main() {
  // 必须用 NoIsolate 版本：默认 databaseFactoryFfi 把 sqlite 丢到独立 isolate，
  // testWidgets 的 FakeAsync 永远等不到真实 I/O，会卡在 pumpAndSettle。
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late AccountDao accountDao;
  late TransactionDao txDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    accountDao = AccountDao(database: database);
    txDao = TransactionDao(database: database);

    // 名字刻意不用「微信钱包」「现金」：AppDatabase 会 seed 4 个同名账户，
    // 用 find.text 断言时会撞车（一次找到两个）。
    await accountDao.insert(
      const AccountModel(
          id: 'acc-a',
          name: '测试钱包A',
          balanceCents: 10000,
          icon: 'wechat',
          createdAt: 1),
    );
    await accountDao.insert(
      const AccountModel(
          id: 'acc-b',
          name: '测试现金B',
          balanceCents: 0,
          icon: 'cash',
          createdAt: 2),
    );
  });

  // 单例内存库：不重置的话下一个用例会撞 UNIQUE constraint failed: accounts.id。
  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 10}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: AccountListScreen()),
      ),
    );
    await settle(tester);
  }

  group('reconcileBalance：平账生成系统流水', () {
    test('正差额记为收入流水，余额对齐到真实值', () async {
      final ReconcileResult result = await accountDao.reconcileBalance(
        accountId: 'acc-a',
        actualBalanceCents: 12000,
      );

      expect(result.beforeCents, 10000);
      expect(result.afterCents, 12000);
      expect(result.deltaCents, 2000);
      expect(result.changed, isTrue);

      final AccountModel? after = await accountDao.getById('acc-a');
      expect(after!.balanceCents, 12000);

      final List<TransactionModel> rows = await txDao.getTransactions();
      final TransactionModel adjustment = rows.firstWhere(
          (TransactionModel t) =>
              t.sourceType == TransactionSource.systemAdjustment);
      expect(adjustment.amountCents, 2000);
      expect(adjustment.type, TransactionType.income);
      expect(adjustment.accountId, 'acc-a');
      expect(adjustment.note, contains('手动平账'));
      expect(adjustment.note, contains('100.00'));
      expect(adjustment.note, contains('120.00'));
    });

    test('负差额记为支出流水，余额对齐到真实值', () async {
      await accountDao.reconcileBalance(
          accountId: 'acc-a', actualBalanceCents: 9500);

      final AccountModel? after = await accountDao.getById('acc-a');
      expect(after!.balanceCents, 9500);

      final List<TransactionModel> rows = await txDao.getTransactions();
      final TransactionModel adjustment = rows.firstWhere(
          (TransactionModel t) =>
              t.sourceType == TransactionSource.systemAdjustment);
      expect(adjustment.amountCents, 500);
      expect(adjustment.type, TransactionType.expense);
    });

    test('差额为 0 时不写任何流水', () async {
      final ReconcileResult result = await accountDao.reconcileBalance(
          accountId: 'acc-a', actualBalanceCents: 10000);

      expect(result.changed, isFalse);
      expect(result.transaction, isNull);
      expect(await txDao.getTransactions(), isEmpty);
    });

    test('平账流水可被 DAO 读回且 source_type 不回落为 manual', () async {
      await accountDao.reconcileBalance(
          accountId: 'acc-a', actualBalanceCents: 9000);

      final List<TransactionModel> rows = await txDao.getTransactions();
      // TransactionSource.fromValue 对未知值静默回落 manual，
      // 所以这条断言同时守住「枚举必须加 systemAdjustment」这件事。
      expect(rows.single.sourceType, TransactionSource.systemAdjustment);
      expect(rows.single.sourceType.value, 'system_adjustment');
    });

    test('账户不存在时抛 StateError 且不留流水', () async {
      await expectLater(
        accountDao.reconcileBalance(
            accountId: 'acc-ghost', actualBalanceCents: 100),
        throwsA(isA<StateError>()),
      );
      expect(await txDao.getTransactions(), isEmpty);
    });
  });

  group('删除约束：有流水只可停用', () {
    test('账户被 account_id 引用时 canDeleteAccount 为 false，删除抛 StateError',
        () async {
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-1',
          amountCents: 300,
          type: TransactionType.expense,
          accountId: 'acc-a',
          date: 1000,
        ),
      );

      expect(await accountDao.canDeleteAccount('acc-a'), isFalse);
      await expectLater(
          accountDao.deleteIfUnused('acc-a'), throwsA(isA<StateError>()));

      // 账户仍在库里，且流水没被动过。
      expect((await accountDao.getById('acc-a'))!.name, '测试钱包A');
      expect((await txDao.getTransactions()).single.id, 'tx-1');
    });

    test('账户只作为转账转入方时也算被引用', () async {
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-transfer',
          amountCents: 500,
          type: TransactionType.transfer,
          accountId: 'acc-a',
          targetAccountId: 'acc-b',
          date: 1000,
        ),
      );

      // acc-b 只出现在 target_account_id 里，漏查这条腿就会误判可删。
      expect(await accountDao.canDeleteAccount('acc-b'), isFalse);
    });

    test('从未记过账的账户可以物理删除', () async {
      await accountDao.insert(
        const AccountModel(
            id: 'acc-new', name: '临时卡', balanceCents: 0, createdAt: 3),
      );

      expect(await accountDao.canDeleteAccount('acc-new'), isTrue);
      expect(await accountDao.deleteIfUnused('acc-new'), isTrue);
      expect(await accountDao.getById('acc-new'), isNull);
    });
  });

  group('AccountListScreen', () {
    testWidgets('页面展示账户与总资产', (WidgetTester tester) async {
      await pumpScreen(tester);

      expect(find.byKey(const ValueKey<String>('account-list-body')),
          findsOneWidget);
      expect(find.text('测试钱包A'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
                find.byKey(const ValueKey<String>('account-balance-acc-a')))
            .data,
        '￥100.00',
      );
    });

    testWidgets('平账弹窗：输入真实余额后余额刷新，并生成调整流水', (WidgetTester tester) async {
      await pumpScreen(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('account-reconcile-acc-a')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('reconcile-dialog')),
          findsOneWidget);
      expect(
        tester
            .widget<Text>(
                find.byKey(const ValueKey<String>('reconcile-current')))
            .data,
        '￥100.00',
      );

      await tester.enterText(
          find.byKey(const ValueKey<String>('reconcile-input')), '88.50');
      await settle(tester);

      // 差额实时计算：88.50 - 100.00 = -11.50
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('reconcile-delta')))
            .data,
        '−￥11.50',
      );

      await tester.tap(find.byKey(const ValueKey<String>('reconcile-confirm')));
      await settle(tester);

      expect(
          find.byKey(const ValueKey<String>('reconcile-dialog')), findsNothing);
      expect(
        tester
            .widget<Text>(
                find.byKey(const ValueKey<String>('account-balance-acc-a')))
            .data,
        '￥88.50',
      );

      final List<TransactionModel> rows = await txDao.getTransactions();
      expect(rows.single.sourceType, TransactionSource.systemAdjustment);
      expect(rows.single.type, TransactionType.expense);
      expect(rows.single.amountCents, 1150);
    });

    testWidgets('停用账户后移入已停用区', (WidgetTester tester) async {
      await pumpScreen(tester);
      expect(find.byKey(const ValueKey<String>('account-archived-header')),
          findsNothing);

      await tester
          .tap(find.byKey(const ValueKey<String>('account-more-acc-b')));
      await settle(tester);
      await tester.tap(find.text('停用账户').last);
      await settle(tester);

      // 已停用区排在所有启用账户之后，视口外不会被 ListView 懒构建，
      // 必须先滚下去才能断言 —— 否则 findsNothing 是「没构建」而不是「没渲染」。
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('account-archived-header')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('account-archived-header')),
          findsOneWidget);
      expect((await accountDao.getById('acc-b'))!.isActive, isFalse);
    });

    testWidgets('删除有流水的账户：提示改用停用，账户仍在', (WidgetTester tester) async {
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-1',
          amountCents: 300,
          type: TransactionType.expense,
          accountId: 'acc-a',
          date: 1000,
        ),
      );
      await pumpScreen(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('account-more-acc-a')));
      await settle(tester);
      await tester.tap(find.text('删除账户').last);
      await settle(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('account-delete-confirm')));
      await settle(tester);

      expect(find.textContaining('请改用「停用」'), findsOneWidget);
      expect(await accountDao.getById('acc-a'), isNotNull);
    });
  });
}
