import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/analytics/presentation/screens/analytics_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 支出排行切维度（V9 一）。
///
/// 关键不是「点了会变」，而是**切完之后每一行说的是同一件事**：
/// 金额是 int 分、占比的分母恒为当月总支出、没挂上对象的落兜底名。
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
    final AccountDao accounts = AccountDao(database: database);
    await accounts.insert(const AccountModel(
        id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1));
    await accounts.insert(const AccountModel(
        id: 'acc-b', name: '招商银行', balanceCents: 0, createdAt: 1));
    final CategoryDao categories = CategoryDao(database: database);
    await categories.insert(const CategoryModel(
        id: 'cat-food', name: '餐饮', type: CategoryType.expense));
    await categories.insert(const CategoryModel(
        id: 'cat-taxi', name: '交通', type: CategoryType.expense));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const AnalyticsScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    for (int i = 0; i < 12 && target.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, -240));
      await settle(tester);
    }
  }

  /// 切到「排行」段（V14 / P0-3）。维度条只在排行段里，不切就找不到。
  Future<void> switchToRanking(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey<String>('analytics-segment-ranking')),
    );
    await settle(tester);
  }

  Future<void> seed({
    required String id,
    required int amountCents,
    String? categoryId,
    String accountId = 'acc-a',
    String? projectId,
    List<String> tags = const <String>[],
  }) async {
    await txDao.insertTransaction(TransactionModel(
      id: id,
      amountCents: amountCents,
      type: TransactionType.expense,
      categoryId: categoryId,
      accountId: accountId,
      projectId: projectId,
      tags: tags,
      note: '测试',
      date: DateTime.now().millisecondsSinceEpoch,
      createdAt: 1,
      updatedAt: 1,
    ));
  }

  testWidgets('维度条四档都在，默认选中分类', (WidgetTester tester) async {
    await seed(id: 'tx-1', amountCents: 1000, categoryId: 'cat-food');
    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchToRanking(tester);
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    await scrollTo(tester, bar);
    expect(bar, findsOneWidget);
    for (final String v in <String>['category', 'project', 'account', 'tag']) {
      expect(
        find.byKey(ValueKey<String>('ranking-dimension-' + v)),
        findsOneWidget,
        reason: v + ' 这一档应该点得到',
      );
    }
  });

  testWidgets('切到账户维度：行名变成账户名，金额按账户聚合', (WidgetTester tester) async {
    await seed(id: 'tx-1', amountCents: 1000, accountId: 'acc-a');
    await seed(id: 'tx-2', amountCents: 2500, accountId: 'acc-a');
    await seed(id: 'tx-3', amountCents: 500, accountId: 'acc-b');
    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchToRanking(tester);
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    await scrollTo(tester, bar);
    await tester
        .tap(find.byKey(const ValueKey<String>('ranking-dimension-account')));
    await settle(tester);
    await scrollTo(
      tester,
      find.byKey(const ValueKey<String>('rank-account-acc-a')),
    );

    expect(find.byKey(const ValueKey<String>('rank-account-acc-a')),
        findsOneWidget);
    expect(find.text('微信钱包'), findsWidgets);
    expect(find.text('招商银行'), findsWidgets);
    // 3500 / 4000 = 88%（四舍五入到整数百分比）。
    expect(find.text('88%'), findsOneWidget);
  });

  testWidgets('切到标签维度：多标签行下面多一句「加起来会超过总支出」', (WidgetTester tester) async {
    await seed(id: 'tx-1', amountCents: 1000, tags: <String>['进货', '摊位']);
    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchToRanking(tester);
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    await scrollTo(tester, bar);
    await tester
        .tap(find.byKey(const ValueKey<String>('ranking-dimension-tag')));
    await settle(tester);
    await scrollTo(tester, find.textContaining('加起来会超过本月总支出'));

    expect(find.text('进货'), findsWidgets);
    expect(find.text('摊位'), findsWidgets);
    expect(find.textContaining('加起来会超过本月总支出'), findsOneWidget);
  });

  testWidgets('切到项目维度：没归属的落「未归属」', (WidgetTester tester) async {
    await seed(id: 'tx-1', amountCents: 1000);
    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchToRanking(tester);
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    await scrollTo(tester, bar);
    await tester
        .tap(find.byKey(const ValueKey<String>('ranking-dimension-project')));
    await settle(tester);
    await scrollTo(
        tester, find.byKey(const ValueKey<String>('rank-project-none')));

    expect(find.text('未归属'), findsWidgets);
  });

  testWidgets('当月没支出时，切维度仍是空态（不会留上一维度的残影）', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchToRanking(tester);
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    await scrollTo(tester, bar);
    await tester
        .tap(find.byKey(const ValueKey<String>('ranking-dimension-account')));
    await settle(tester);
    await scrollTo(
      tester,
      find.byKey(const ValueKey<String>('analytics-ranking-empty')),
    );

    expect(find.byKey(const ValueKey<String>('analytics-ranking-empty')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('analytics-ranking')), findsNothing);
  });
}
