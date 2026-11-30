import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/snapshot_model.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/snapshot_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/account_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/category_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/filter_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/transaction_providers.dart';
import 'package:ledger/features/transactions/presentation/widgets/batch_action_bar.dart';

/// 批量操作条（指令 22 二②）的交互契约。
///
/// 批量删除是不可撤销的操作，所以这里盯死两件事：
/// 没选中就不出现；执行前必须先存快照、必须过一次确认。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late TransactionDao txDao;
  late SnapshotDao snapshotDao;
  late ProviderContainer container;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    snapshotDao = SnapshotDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 10000, createdAt: 1),
    );
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-b', name: '银行卡', balanceCents: 0, createdAt: 2),
    );
    for (int i = 1; i <= 3; i++) {
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-' + i.toString(),
          amountCents: 1000,
          type: TransactionType.expense,
          accountId: 'acc-a',
          date: 1,
        ),
      );
    }
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.resetForTest();
  });

  Widget wrap() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: SizedBox.shrink(),
            bottomNavigationBar: BatchActionBar(),
          ),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('一笔都没选时整条不出现', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(
        find.byKey(const ValueKey<String>('batch-action-bar')), findsNothing);
  });

  testWidgets('选中两笔后条出现，左边写着笔数', (WidgetTester tester) async {
    container
        .read(batchSelectionProvider.notifier)
        .selectAll(<String>['tx-1', 'tx-2']);

    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(
        find.byKey(const ValueKey<String>('batch-action-bar')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('batch-count')))
          .data,
      '2 笔',
    );
  });

  testWidgets('删除要先确认，取消就一笔不少', (WidgetTester tester) async {
    container
        .read(batchSelectionProvider.notifier)
        .selectAll(<String>['tx-1', 'tx-2']);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('batch-delete')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('batch-confirm-dialog')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey<String>('batch-confirm-cancel')));
    await settle(tester);

    expect((await txDao.queryTransactions()).length, 3);
    expect(await snapshotDao.count(), 0, reason: '取消连快照都不该产生');
  });

  testWidgets('确认删除后：先存一份快照，再删掉这两笔，选中态清空', (WidgetTester tester) async {
    container
        .read(batchSelectionProvider.notifier)
        .selectAll(<String>['tx-1', 'tx-2']);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('batch-delete')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('batch-confirm-ok')));
    await settle(tester);

    final List<TransactionModel> rows = await txDao.queryTransactions();
    expect(rows.length, 1);
    expect(rows.single.id, 'tx-3');

    expect(await snapshotDao.count(), 1, reason: '批量删除前必须留一份能退回去的');
    expect(
      (await snapshotDao.list()).single.reason,
      kSnapshotReasonBeforeBatch,
    );

    expect(container.read(batchSelectionProvider), isEmpty);
    expect(
        find.byKey(const ValueKey<String>('batch-action-bar')), findsNothing);
  });

  testWidgets('改账户的预览金额按分格式化，方向号与符号都对', (WidgetTester tester) async {
    // 预览是「这笔钱会从哪走到哪」，两个数必须和实际冲正同符号；
    // 金额本身走 Money.formatCents —— 用 /100 转 double 在大额上会丢位，
    // 而预览一旦和真实结果差一分，它比不给预览更糟。
    await container.read(accountListNotifierProvider.future);
    // 余额预览从已加载的流水里取（_rowsOf），不预加载就是空池 ——
    // 预览会静默消失，而「没有预览」正是这一条要防的事。
    await container.read(transactionListNotifierProvider.future);
    container
        .read(batchSelectionProvider.notifier)
        .selectAll(<String>['tx-1', 'tx-2']);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('batch-account')));
    await settle(tester);
    await tester
        .tap(find.byKey(const ValueKey<String>('quick-pick-item-acc-b')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('batch-confirm-dialog')),
        findsOneWidget);
    expect(find.text('−￥20.00'), findsOneWidget, reason: '微信钱包要扣掉两笔');
    expect(find.text('+￥20.00'), findsOneWidget, reason: '银行卡收到这两笔');
  });

  testWidgets('改分类也要先确认，确认后三笔分类一起变', (WidgetTester tester) async {
    await CategoryDaoHelper.insertFood(database);
    // 先把分类列表加载完再点：AsyncNotifier 第一次读是 loading，
    // 这时弹层拿到的是空列表，只会显示「没有可用分类」。
    await container.read(categoryListNotifierProvider.future);
    container
        .read(batchSelectionProvider.notifier)
        .selectAll(<String>['tx-1', 'tx-2']);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('batch-category')));
    await settle(tester);
    await tester
        .tap(find.byKey(const ValueKey<String>('quick-pick-item-cat-food')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('batch-confirm-ok')));
    await settle(tester);

    final List<TransactionModel> rows = await txDao.queryTransactions();
    final List<String?> changed = <String?>[
      for (final TransactionModel row in rows)
        if (row.id == 'tx-1' || row.id == 'tx-2') row.categoryId,
    ];
    expect(changed, <String?>['cat-food', 'cat-food']);
    expect(rows.firstWhere((TransactionModel r) => r.id == 'tx-3').categoryId,
        isNull);
  });
}

/// 分类种子：批量改分类要先有一个可选分类。
class CategoryDaoHelper {
  const CategoryDaoHelper._();

  static Future<void> insertFood(Database database) async {
    await CategoryDao(database: database).insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
  }
}
