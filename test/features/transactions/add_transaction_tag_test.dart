import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/screens/add_transaction_screen.dart';

/// 记账页的标签入口（V7 三）。
///
/// 标签是记账页上唯一一个「要点开弹层才能填」的字段，所以这一段测的是
/// 它的四道门：
/// 1. 默认只露一个「标签」按钮，不占常驻输入框；
/// 2. 加完一个标签，胶囊当场出现，按钮仍在（可以再加）；
/// 3. 同一个标签加两次只有一个；
/// 4. 编辑旧流水时，原来的标签要回填出来 —— 这一条最容易漏：
///    TransactionModel.tags 是 unmodifiable，直接赋值会在第一次
///    添加时抛 UnsupportedError。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late ProviderContainer container;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
    await AccountDao(database: database).insert(
      const AccountModel(
        id: 'acc-a',
        name: '微信钱包',
        balanceCents: 0,
        createdAt: 1,
      ),
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  void sizePhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget wrap({TransactionModel? editing}) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: AddTransactionScreen(initialTransaction: editing),
        ),
      );

  testWidgets('默认只露一个「标签」按钮，没有常驻输入框', (WidgetTester tester) async {
    sizePhone(tester);
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('add-tx-tag-add')),
      findsOneWidget,
      reason: '没有标签时也要有一个能点的入口',
    );
    expect(
      find.byKey(const ValueKey<String>('tag-picker-sheet')),
      findsNothing,
      reason: '弹层不该在进页时就存在',
    );
  });

  testWidgets('点按钮开弹层，确认后标签胶囊当场出现', (WidgetTester tester) async {
    sizePhone(tester);
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('add-tx-tag-add')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey<String>('tag-picker-sheet')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-picker-input')),
      '进货',
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tag-picker-confirm')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('add-tx-tag-进货')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('add-tx-tag-add')),
      findsOneWidget,
      reason: '加完一个还能再加',
    );
  });

  testWidgets('同一个标签加两次也只有一个', (WidgetTester tester) async {
    sizePhone(tester);
    await tester.pumpWidget(wrap());
    await settle(tester);

    for (int i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey<String>('add-tx-tag-add')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('tag-picker-input')),
        '进货',
      );
      await settle(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('tag-picker-confirm')));
      await settle(tester);
    }

    expect(find.byKey(const ValueKey<String>('add-tx-tag-进货')), findsOneWidget);
  });

  testWidgets('点 × 摘掉标签', (WidgetTester tester) async {
    sizePhone(tester);
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('add-tx-tag-add')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-picker-input')),
      '报销',
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tag-picker-confirm')));
    await settle(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('add-tx-tag-remove-报销')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('add-tx-tag-报销')), findsNothing);
  });

  testWidgets('编辑旧流水时把原来的标签回填出来', (WidgetTester tester) async {
    sizePhone(tester);
    const TransactionModel old = TransactionModel(
      id: 'tx-old',
      amountCents: 1200,
      type: TransactionType.expense,
      accountId: 'acc-a',
      date: 1,
      tags: <String>['进货', '报销'],
      createdAt: 1,
      updatedAt: 1,
    );
    await TransactionDao(database: database).insertTransaction(old);

    await tester.pumpWidget(wrap(editing: old));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('add-tx-tag-进货')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('add-tx-tag-报销')), findsOneWidget);

    // 回填出来的是可变的副本：再点一次「标签」加一个，不该抛
    // UnsupportedError（tags 原先是 unmodifiable 的那个坑）。
    await tester.tap(find.byKey(const ValueKey<String>('add-tx-tag-add')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-picker-input')),
      '打车',
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tag-picker-confirm')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('add-tx-tag-打车')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
