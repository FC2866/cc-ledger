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
import 'package:ledger/features/transactions/presentation/screens/tag_manage_screen.dart';

/// 标签管理页（V7 三）。
///
/// 标签在库里只是流水上的一个 JSON 数组列，没有主数据 —— 所以「改一个
/// 标签名」这件事只能靠整批事务。这一页测三件事：
/// 1. 有多少标签、各挂几笔，顺序按笔数从多到少；
/// 2. 改名改的是全部挂着它的流水，撞名会合并；
/// 3. 删除要先确认，且只摘标签不动金额。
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
    List<String> tags = const <String>[],
    int amountCents = 1000,
  }) async {
    await TransactionDao(database: database).insertTransaction(
      TransactionModel(
        id: id,
        amountCents: amountCents,
        type: TransactionType.expense,
        accountId: 'acc-a',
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
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const TagManageScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('没有标签时给一句「在哪儿加」', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(
        find.byKey(const ValueKey<String>('tag-manage-empty')), findsOneWidget);
    expect(
      find.text('标签在记账页里加：写完金额点「标签」，写「进货」「报销」都行。'),
      findsOneWidget,
    );
  });

  testWidgets('标签按笔数从多到少排，每行报「几笔」', (WidgetTester tester) async {
    await seed(id: 't1', tags: const <String>['进货']);
    await seed(id: 't2', tags: const <String>['进货']);
    await seed(id: 't3', tags: const <String>['进货', '报销']);

    await pumpScreen(tester);

    expect(find.byKey(const ValueKey<String>('tag-row-进货')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tag-row-报销')), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);

    // 笔数多的在前：标签页的第一屏应该是最常用的那几个。
    final double topMore =
        tester.getTopLeft(find.byKey(const ValueKey<String>('tag-row-进货'))).dy;
    final double topLess =
        tester.getTopLeft(find.byKey(const ValueKey<String>('tag-row-报销'))).dy;
    expect(topMore, lessThan(topLess));
  });

  testWidgets('改名改的是全部挂着它的流水', (WidgetTester tester) async {
    await seed(id: 't1', tags: const <String>['进货']);
    await seed(id: 't2', tags: const <String>['进货']);
    await pumpScreen(tester);

    await tester.tap(find.byKey(const ValueKey<String>('tag-rename-进货')));
    await settle(tester);
    expect(
        find.byKey(const ValueKey<String>('tag-rename-sheet')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-rename-field')),
      '采买',
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tag-rename-confirm')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('tag-row-采买')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tag-row-进货')), findsNothing);
    expect(find.text('2 笔'), findsOneWidget);

    // 库里两笔都改到了，不是只改第一笔。
    final List<TransactionModel> rows = await TransactionDao(database: database)
        .queryTransactions(scope: LedgerScope.all);
    expect(rows.every((TransactionModel t) => t.tags.contains('采买')), isTrue);
  });

  testWidgets('删除要先确认，确认后只摘标签不动金额', (WidgetTester tester) async {
    await seed(id: 't1', tags: const <String>['进货'], amountCents: 2500);
    await pumpScreen(tester);

    await tester.tap(find.byKey(const ValueKey<String>('tag-delete-进货')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('tag-delete-dialog')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('tag-delete-cancel')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey<String>('tag-row-进货')),
      findsOneWidget,
      reason: '点取消不该动数据',
    );

    await tester.tap(find.byKey(const ValueKey<String>('tag-delete-进货')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tag-delete-ok')));
    await settle(tester);

    expect(
        find.byKey(const ValueKey<String>('tag-manage-empty')), findsOneWidget);
    final List<TransactionModel> rows = await TransactionDao(database: database)
        .queryTransactions(scope: LedgerScope.all);
    expect(rows.single.tags, isEmpty);
    expect(rows.single.amountCents, 2500, reason: '摘标签不改金额');
  });
}
