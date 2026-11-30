import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/search_providers.dart';
import 'package:ledger/features/transactions/presentation/screens/transaction_search_screen.dart';

/// 全账本搜索页（V7 一）。
///
/// 搜索的关键不是「能搜到」，而是三条边界：
/// 1. 没输入时不把整本账倒出来（那不是搜索，是首页）；
/// 2. 搜不到时说的是「没找到这个词」，不是「没有流水」；
/// 3. 搜的是备注、标签、金额三处 —— 用户不会记得自己把线索写在哪个字段。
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

  Future<void> seed({
    required String id,
    int amountCents = 1000,
    String? note,
    List<String> tags = const <String>[],
  }) async {
    await TransactionDao(database: database).insertTransaction(
      TransactionModel(
        id: id,
        amountCents: amountCents,
        type: TransactionType.expense,
        accountId: 'acc-a',
        note: note,
        tags: tags,
        date: 1,
        createdAt: 1,
        updatedAt: 1,
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: TransactionSearchScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(
      find.byKey(const ValueKey<String>('search-field')),
      text,
    );
    await settle(tester);
  }

  testWidgets('进页先给一句「能搜什么」，不把整本账倒出来', (WidgetTester tester) async {
    await seed(id: 't1', note: '早餐 豆浆油条');
    await pumpScreen(tester);

    expect(find.byKey(const ValueKey<String>('search-hint')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('search-result-count')),
      findsNothing,
      reason: '没输入就没有「几笔」，否则等于把首页搬到搜索页',
    );
    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsNothing);
  });

  testWidgets('搜备注能搜到，结果条报「几笔 · 含什么」', (WidgetTester tester) async {
    await seed(id: 't1', note: '早餐 豆浆油条');
    await seed(id: 't2', note: '午饭 盖饭');
    await pumpScreen(tester);

    await type(tester, '早餐');

    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tx-tile-t2')), findsNothing);
    final Text header = tester.widget<Text>(
      find.byKey(const ValueKey<String>('search-result-count')),
    );
    expect(header.data, '1 笔 · 含「早餐」');
  });

  testWidgets('搜标签也能搜到', (WidgetTester tester) async {
    await seed(id: 't1', note: '小摊', tags: const <String>['进货']);
    await seed(id: 't2', note: '小摊', tags: const <String>['报销']);
    await pumpScreen(tester);

    await type(tester, '进货');

    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tx-tile-t2')), findsNothing);
  });

  testWidgets('搜不到时说的是「没找到这个词」', (WidgetTester tester) async {
    await seed(id: 't1', note: '早餐 豆浆油条');
    await pumpScreen(tester);

    await type(tester, '不存在的词');

    expect(find.byKey(const ValueKey<String>('search-empty')), findsOneWidget);
    expect(find.text('没找到「不存在的词」'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('txlist-empty')),
      findsNothing,
      reason: '空的是「这个词没命中」，不是「这个视角没有流水」',
    );
  });

  testWidgets('清空按钮把词和结果一起收掉', (WidgetTester tester) async {
    await seed(id: 't1', note: '早餐 豆浆油条');
    await pumpScreen(tester);

    await type(tester, '早餐');
    expect(find.byKey(const ValueKey<String>('search-clear')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('search-clear')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('search-hint')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('search-clear')), findsNothing);
    expect(container.read(searchKeywordProvider), '');
  });

  test('关键词为空时结果 provider 不查库，有关键词才查', () async {
    await seed(id: 't1', note: '早餐 豆浆油条');

    final List<TransactionModel> empty =
        await container.read(searchResultsProvider('').future);
    expect(empty, isEmpty);

    final List<TransactionModel> hit =
        await container.read(searchResultsProvider('早餐').future);
    expect(hit, hasLength(1));
  });
}
