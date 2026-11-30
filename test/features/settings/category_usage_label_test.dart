import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/settings/presentation/category_manage_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 分类格下面的「23 笔 · 18%」（V12 批 2）。
///
/// 这一行的意义是「哪个分类该合并、哪个该归档」。所以三件事必须对：
/// 笔数、占比、以及「一笔都没有」时不写 0%（写「本月未用」）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '现金', balanceCents: 0, createdAt: 1),
    );
    final CategoryDao categories = CategoryDao(database: database);
    await categories.insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-taxi', name: '交通', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-idle', name: '通讯', type: CategoryType.expense),
    );

    final TransactionDao transactions = TransactionDao(database: database);
    final int now = DateTime.now().millisecondsSinceEpoch;
    // 餐饮 3 笔共 300 元，交通 1 笔 100 元 -> 餐饮 75%、交通 25%。
    for (final List<Object> row in <List<Object>>[
      <Object>['t1', 10000, 'cat-food'],
      <Object>['t2', 10000, 'cat-food'],
      <Object>['t3', 10000, 'cat-food'],
      <Object>['t4', 10000, 'cat-taxi'],
    ]) {
      await transactions.insertTransaction(
        TransactionModel.createFromCents(
          id: row[0] as String,
          amountCents: row[1] as int,
          type: TransactionType.expense,
          categoryId: row[2] as String,
          accountId: 'acc-a',
          date: now,
        ),
        writeLog: false,
      );
    }
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CategoryManageScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  String labelOf(WidgetTester tester, String id) {
    return tester
        .widget<Text>(find.byKey(ValueKey<String>('category-usage-' + id)))
        .data!;
  }

  testWidgets('格子下面写笔数与占比', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(labelOf(tester, 'cat-food'), '3 笔 · 75%');
    expect(labelOf(tester, 'cat-taxi'), '1 笔 · 25%');
  });

  testWidgets('一笔都没记过的分类写「本月未用」，不写 0 笔 0%', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(labelOf(tester, 'cat-idle'), '本月未用');
  });

  testWidgets('占比不足 1% 写「<1%」而不是「0%」', (WidgetTester tester) async {
    // 再加一笔 5 万元的支出：餐饮那 300 元就只占 0.6%，四舍五入是 0%。
    // 写 0% 会让用户以为这一格没被统计到。
    await CategoryDao(database: database).insert(
      const CategoryModel(
          id: 'cat-big', name: '房租', type: CategoryType.expense),
    );
    await TransactionDao(database: database).insertTransaction(
      TransactionModel.createFromCents(
        id: 't-big',
        amountCents: 5000000,
        type: TransactionType.expense,
        categoryId: 'cat-big',
        accountId: 'acc-a',
        date: DateTime.now().millisecondsSinceEpoch,
      ),
      writeLog: false,
    );

    await pumpScreen(tester);
    expect(labelOf(tester, 'cat-food'), contains('<1%'));
  });
}
