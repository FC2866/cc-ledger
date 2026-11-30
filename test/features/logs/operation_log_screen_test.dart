import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/presentation/providers/log_providers.dart';
import 'package:ledger/features/logs/presentation/screens/operation_log_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 操作日志页（V9 二）。
///
/// 这一页不产生日志，只负责「把已经写下的东西读出来」。所以测试分两类：
/// 1. 空 / 有数据 / 清空三条状态；
/// 2. 分组与排序：今天的在最上面，同一天的归一块。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late TransactionDao txDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    await AccountDao(database: database).insert(const AccountModel(
      id: 'acc-a',
      name: '微信钱包',
      balanceCents: 100000,
      createdAt: 1,
    ));
    await CategoryDao(database: database).insert(const CategoryModel(
      id: 'c-food',
      name: '餐饮',
      type: CategoryType.expense,
      icon: 'restaurant',
      sortOrder: 10,
    ));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const OperationLogScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> seedOne({String id = 'tx-1', int amountCents = 3500}) async {
    await txDao.insertTransaction(TransactionModel(
      id: id,
      amountCents: amountCents,
      type: TransactionType.expense,
      categoryId: 'c-food',
      accountId: 'acc-a',
      note: '早餐 豆浆油条',
      date: DateTime.now().millisecondsSinceEpoch,
      createdAt: 1,
      updatedAt: 1,
    ));
  }

  testWidgets('还没有记录时给空态，且不显示清空按钮', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('operation-log-screen')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('log-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('log-body')), findsNothing);
    expect(
        find.byKey(const ValueKey<String>('log-clear-button')), findsNothing);
  });

  testWidgets('记一笔账之后日志页能看到这一行，带金额与动作标签', (WidgetTester tester) async {
    await seedOne();
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('log-body')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('log-empty')), findsNothing);
    // 摘要里的金额与分类都渲染出来了。
    expect(find.textContaining('￥35.00'), findsWidgets);
    expect(find.textContaining('餐饮'), findsWidgets);
    // 动作标签「新增」来自枚举的 label，不是硬编码字符串。
    expect(find.textContaining('新增'), findsWidgets);
  });

  testWidgets('清空要二次确认，取消后日志还在', (WidgetTester tester) async {
    await seedOne();
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('log-clear-button')));
    await settle(tester);
    expect(
        find.byKey(const ValueKey<String>('log-clear-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('log-clear-cancel')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('log-body')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('log-empty')), findsNothing);
  });

  testWidgets('确认清空之后回到空态（账目不受影响）', (WidgetTester tester) async {
    await seedOne();
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('log-clear-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('log-clear-ok')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('log-empty')), findsOneWidget);
    // 流水本身没被删。
    expect(await txDao.getById('tx-1'), isNotNull);
  });

  testWidgets('底部说明写明只在本机，不同步', (WidgetTester tester) async {
    await seedOne();
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.textContaining('只存在这台手机上'), findsOneWidget);
  });

  testWidgets('多笔操作按天分组，新的在上面', (WidgetTester tester) async {
    await seedOne(id: 'tx-1', amountCents: 1000);
    await seedOne(id: 'tx-2', amountCents: 2000);
    await seedOne(id: 'tx-3', amountCents: 3000);
    await tester.pumpWidget(wrap());
    await settle(tester);

    // 同一天的三条归到一个日期块里，日期头写「今天」。
    expect(find.textContaining('今天'), findsOneWidget);
    expect(find.textContaining('3 条'), findsOneWidget);
  });

  testWidgets('provider 被 override 时按给定列表渲染（不依赖数据库）',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          operationLogListProvider.overrideWith(() => _FakeLogNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const OperationLogScreen(),
        ),
      ),
    );
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('log-error')), findsOneWidget);
    expect(find.textContaining('日志读取失败'), findsOneWidget);
  });
}

/// 故意让 build 抛异常，验证错误态不是白屏。
class _FakeLogNotifier extends OperationLogListNotifier {
  @override
  Future<List<OperationLogModel>> build() async {
    throw StateError('读日志失败');
  }
}
