import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/assistant_defaults_provider.dart';
import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/ai_assistant/presentation/screens/ai_assistant_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';

/// 「聊聊」页的交互契约（V31）。
///
/// 这一批守的是 +53 上被用户抓到的三件事：
/// 1. 卡片那一行点下去必须**真的弹层**（+53 把 onEdit 接成了「原样替换」，
///    等于点了个寂寞）；
/// 2. 缺分类时「记下来」不能是死按钮 —— 点它应该直接把人送进补全弹层；
/// 3. 用户设过默认分类时，句子里没提分类也不该再挂「未分类」。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(const AccountModel(
      id: 'acc-wechat',
      name: '微信钱包',
      balanceCents: 100000,
      createdAt: 1,
    ));
    final CategoryDao categories = CategoryDao(database: database);
    await categories.insert(const CategoryModel(
      id: 'cat-food',
      name: '餐饮',
      type: CategoryType.expense,
      sortOrder: 10,
    ));
    await categories.insert(const CategoryModel(
      id: 'cat-taxi',
      name: '交通',
      type: CategoryType.expense,
      sortOrder: 20,
    ));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap(InMemorySecureKeyValueStore store) => ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          secureKeyValueStoreProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const AiAssistantScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> say(WidgetTester tester, String text) async {
    await tester.enterText(
        find.byKey(const ValueKey<String>('assistant-input')), text);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('assistant-send')));
    await settle(tester);
  }

  group('口语记账', () {
    testWidgets('「今天花了15吃饭」直接是可记状态', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(InMemorySecureKeyValueStore()));
      await settle(tester);
      await say(tester, '今天花了15吃饭');

      expect(find.byKey(const ValueKey<String>('assistant-tx-confirm')),
          findsOneWidget);
      // 按钮上写「记下来」而不是「补全」，说明这条不用再补了。
      expect(
        tester
            .widget<FilledButton>(
                find.byKey(const ValueKey<String>('assistant-tx-confirm')))
            .onPressed,
        isNotNull,
      );
      expect(find.text('记下来'), findsOneWidget);
    });

    testWidgets('缺分类时按钮是「补全」，点它打开补全弹层', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(InMemorySecureKeyValueStore()));
      await settle(tester);
      await say(tester, '今天 15');

      expect(find.text('补全'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('assistant-draft-editor')),
          findsNothing);

      await tester
          .tap(find.byKey(const ValueKey<String>('assistant-tx-confirm')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('assistant-draft-editor')),
          findsOneWidget);
    });

    testWidgets('点卡片那一行会真的弹出编辑层', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(InMemorySecureKeyValueStore()));
      await settle(tester);
      await say(tester, '今天 15');

      final Finder row = find.byWidgetPredicate((Widget w) {
        final Key? key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('assistant-tx-row-');
      });
      expect(row, findsOneWidget);

      await tester.tap(row);
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('assistant-draft-editor')),
          findsOneWidget);
    });
  });

  group('默认分类', () {
    testWidgets('设过默认支出分类，句子里没提分类也带上', (WidgetTester tester) async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
        <String, String>{
          AssistantDefaultsNotifier.expenseKey: 'cat-food',
        },
      );
      await tester.pumpWidget(wrap(store));
      await settle(tester);
      await say(tester, '今天 15');

      // 有了默认分类，这一条就已经齐全了 —— 按钮回到「记下来」。
      expect(find.text('记下来'), findsOneWidget);
      expect(find.text('补全'), findsNothing);
      expect(find.textContaining('餐饮'), findsWidgets);
    });

    testWidgets('默认分类指向已删除的 id 时静默退回未分类，不乱塞', (WidgetTester tester) async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
        <String, String>{
          AssistantDefaultsNotifier.expenseKey: 'cat-gone',
        },
      );
      await tester.pumpWidget(wrap(store));
      await settle(tester);
      await say(tester, '今天 15');

      expect(find.text('补全'), findsOneWidget);
    });
  });

  group('问句不是记账', () {
    Future<void> expectQuery(WidgetTester tester, String text) async {
      await tester.pumpWidget(wrap(InMemorySecureKeyValueStore()));
      await settle(tester);
      await say(tester, text);

      // 关键断言：问句绝不能长出记账卡。+55 那版把「一共」里的「一」
      // 当成 1 元，于是「这个月一共支出多少」被记成 ￥1.00。
      expect(find.byKey(const ValueKey<String>('assistant-tx-confirm')),
          findsNothing);
      expect(find.textContaining('待记账'), findsNothing);
      final Finder card = find.byWidgetPredicate((Widget w) {
        final Key? key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('assistant-query-card-');
      });
      expect(card, findsOneWidget);
    }

    testWidgets('「这个月一共支出多少」出查账卡', (WidgetTester tester) async {
      await expectQuery(tester, '这个月一共支出多少');
    });

    testWidgets('「今年一共支出多少钱」出查账卡', (WidgetTester tester) async {
      await expectQuery(tester, '今年一共支出多少钱');
    });

    testWidgets('「今天花了多少」出查账卡', (WidgetTester tester) async {
      await expectQuery(tester, '今天花了多少');
    });
  });
}
