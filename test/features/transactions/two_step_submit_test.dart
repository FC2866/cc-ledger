import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/screens/add_transaction_screen.dart';

/// 记账页两段式提交（V12 批 0）。
///
/// 键盘展开时底部按钮是「确定金额」，按一下只收起键盘，**不落库**；
/// 收起后它才是「确定记账」。这里钉住三件事：
/// 1. 第一级按完库里还是 0 笔（不能让人以为自己记上了）
/// 2. 第一级按完键盘真的收起了（否则下一步还是被挡着）
/// 3. 第二级按完真的落库
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late TransactionDao transactions;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    transactions = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '现金', balanceCents: 100000, createdAt: 1),
    );
    await CategoryDao(database: database).insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 16}) async {
    for (int i = 0; i < frames; i++) {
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
          home: const AddTransactionScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> enterAmount(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('amount-bar')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('keypad-1')));
    await tester.tap(find.byKey(const ValueKey<String>('keypad-2')));
    await tester.tap(find.byKey(const ValueKey<String>('keypad-dot')));
    await tester.tap(find.byKey(const ValueKey<String>('keypad-5')));
    await tester.pump();
  }

  testWidgets('键盘展开时按钮写「确定金额」，按完不落库且键盘收起', (WidgetTester tester) async {
    await pumpScreen(tester);
    await enterAmount(tester);

    final Finder submit = find.byKey(const ValueKey<String>('add-tx-submit'));
    expect(submit, findsOneWidget);
    expect(find.textContaining('确定金额'), findsOneWidget);

    await tester.tap(submit);
    await settle(tester);

    expect(
      await transactions.count(),
      0,
      reason: '第一级只收键盘，不能写库 —— 否则用户以为已经记上了',
    );
    // 键盘收起：遮罩消失、按钮回到「确定记账」。
    expect(
        find.byKey(const ValueKey<String>('add-tx-pad-dim')), findsOneWidget);
    expect(find.textContaining('确定记账'), findsOneWidget);
  });

  testWidgets('收起后再按一次才落库', (WidgetTester tester) async {
    await pumpScreen(tester);
    await enterAmount(tester);

    final Finder submit = find.byKey(const ValueKey<String>('add-tx-submit'));
    await tester.tap(submit);
    await settle(tester);

    // 收起之后才有机会选分类和账户 —— 这正是两段式要的顺序。
    await tester
        .tap(find.byKey(const ValueKey<String>('category-tile-cat-food')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('add-tx-account-pill')));
    await settle(tester);
    await tester
        .tap(find.byKey(const ValueKey<String>('quick-pick-item-acc-a')));
    await settle(tester);

    await tester.tap(submit);
    await settle(tester, frames: 24);

    expect(await transactions.count(), 1);
  });

  testWidgets('算式没折叠时，第一级按完折成结果再收起', (WidgetTester tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const ValueKey<String>('amount-bar')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('keypad-1')));
    await tester.tap(find.byKey(const ValueKey<String>('keypad-+')));
    await tester.tap(find.byKey(const ValueKey<String>('keypad-2')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('add-tx-submit')));
    await settle(tester);

    // 1+2 折成 3.00。显示屏把整数与小数拆成两个 Text（为了给小数换字号），
    // 所以断言落在整数那个 key 上；顺带确认算式已经没了。
    final Text whole = tester.widget<Text>(
      find.byKey(const ValueKey<String>('display-amount-whole')),
    );
    expect(whole.data, '3');
    expect(
        find.byKey(const ValueKey<String>('display-expression')), findsNothing,
        reason: '折叠态不画表达式行');
    expect(await transactions.count(), 0);
  });
}
