import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/assistant_defaults_provider.dart';
import 'package:ledger/app/nav_registry.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/auto_capture/domain/capture_draft_pool.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/features/ai_assistant/domain/ai/ai_settings.dart';
import 'package:ledger/features/settings/presentation/ai_settings_screen.dart';
import 'package:ledger/features/settings/presentation/assistant_defaults_screen.dart';
import 'package:ledger/features/settings/presentation/local_data_screen.dart';
import 'package:ledger/features/settings/presentation/settings_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';

/// V36：设置主页从「内嵌组」改成「一行入口 + 二级页」之后的守线测试。
///
/// 守四件事：
/// 1. 主页两段各只剩一行入口，旧的内嵌 key 必须消失 —— 否则说明有人把
///    长组又塞回主页了，用户每天的设置页又要滚两屏；
/// 2. 入口右侧那一格状态值是真的算出来的（不是写死的「已设」）；
/// 3. 点入口能进二级页，二级页里三行 / 四行齐全；
/// 4. 二级页里改一项真的会落盘 —— 拆页最容易出的错就是「页拆了，没接线」。
void main() {
  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late InMemorySecureKeyValueStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    store = InMemorySecureKeyValueStore();
    final AccountDao accounts = AccountDao();
    final CategoryDao categories = CategoryDao();
    await accounts.insert(const AccountModel(
      id: 'acc-wechat',
      name: '微信钱包',
      balanceCents: 100000,
      createdAt: 0,
    ));
    await categories.insert(const CategoryModel(
      id: 'cat-food',
      name: '餐饮',
      type: CategoryType.expense,
    ));
    await categories.insert(const CategoryModel(
      id: 'cat-salary',
      name: '工资',
      type: CategoryType.income,
    ));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 20}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget wrap(Widget home) {
    return ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
        secureKeyValueStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp(home: home),
    );
  }

  group('设置主页 · 两段都是一个入口', () {
    Future<void> pumpSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const SettingsScreen()));
      await settle(tester);
    }

    testWidgets('记账默认值只剩一行入口，旧的三行不在了', (WidgetTester tester) async {
      await pumpSettings(tester);

      expect(
        find.byKey(const ValueKey<String>('settings-assistant-defaults-group')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-assistant-defaults-entry')),
        findsOneWidget,
      );
      // 三项都没设时，右侧那格必须说「未设」而不是「0 / 3」。
      final Text value = tester.widget<Text>(
        find.byKey(
            const ValueKey<String>('settings-assistant-defaults-entry-value')),
      );
      expect(value.data, '未设');
      expect(
        find.byKey(const ValueKey<String>('settings-assistant-account')),
        findsNothing,
      );
      expect(
        find.byKey(
            const ValueKey<String>('settings-assistant-category-expense')),
        findsNothing,
      );
    });

    testWidgets('AI 分析只剩一行入口，四行凭据不在了', (WidgetTester tester) async {
      await pumpSettings(tester);

      expect(
        find.byKey(const ValueKey<String>('settings-ai-group')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('settings-ai-entry')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-ai-enabled')),
        findsNothing,
      );
      expect(
          find.byKey(const ValueKey<String>('settings-ai-key')), findsNothing);
    });

    testWidgets('点记账默认值入口进二级页', (WidgetTester tester) async {
      await pumpSettings(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('settings-assistant-defaults-entry')),
      );
      await settle(tester, frames: 40);

      expect(
        find.byKey(const ValueKey<String>('assistant-defaults-screen')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('assistant-defaults-account')),
        findsOneWidget,
      );
      expect(
        find.byKey(
            const ValueKey<String>('assistant-defaults-category-expense')),
        findsOneWidget,
      );
      expect(
        find.byKey(
            const ValueKey<String>('assistant-defaults-category-income')),
        findsOneWidget,
      );
    });

    testWidgets('点 AI 入口进二级页', (WidgetTester tester) async {
      await pumpSettings(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('settings-ai-entry')),
      );
      await settle(tester, frames: 40);

      expect(find.byKey(const ValueKey<String>('ai-settings-screen')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ai-settings-enabled')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ai-settings-base-url')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ai-settings-model')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ai-settings-key')),
          findsOneWidget);
    });
  });

  group('记账默认值二级页', () {
    testWidgets('选账户后落盘，页面右侧同步出现名字', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const AssistantDefaultsScreen()));
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('assistant-defaults-account')),
      );
      await settle(tester, frames: 30);

      await tester.tap(find.byKey(const ValueKey<String>('pick-acc-wechat')));
      await settle(tester, frames: 30);

      expect(
        store.snapshot[AssistantDefaultsNotifier.accountKey],
        'acc-wechat',
      );
      final Text value = tester.widget<Text>(
        find.byKey(const ValueKey<String>('assistant-defaults-account-value')),
      );
      expect(value.data, '微信钱包');
    });

    testWidgets('支出分类只列支出项，收入项不出现', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const AssistantDefaultsScreen()));
      await settle(tester);

      await tester.tap(
        find.byKey(
            const ValueKey<String>('assistant-defaults-category-expense')),
      );
      await settle(tester, frames: 30);

      expect(
          find.byKey(const ValueKey<String>('pick-cat-food')), findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('pick-cat-salary')), findsNothing);
    });

    testWidgets('选「不设默认」会清空已存的值', (WidgetTester tester) async {
      await store.write(AssistantDefaultsNotifier.accountKey, 'acc-wechat');
      await tester.pumpWidget(wrap(const AssistantDefaultsScreen()));
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('assistant-defaults-account')),
      );
      await settle(tester, frames: 30);

      await tester.tap(find.byKey(const ValueKey<String>('pick-clear')));
      await settle(tester, frames: 30);

      expect(
        store.snapshot[AssistantDefaultsNotifier.accountKey] ?? '',
        isEmpty,
      );
    });
  });

  group('AI 分析二级页', () {
    testWidgets('没有 Key 时说明四个按钮不会发请求', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const AiSettingsScreen()));
      await settle(tester);

      expect(find.textContaining('还没填'), findsWidgets);
      expect(find.textContaining('现在：'), findsOneWidget);
    });

    testWidgets('填了 Key 只显示掩码，绝不回显明文', (WidgetTester tester) async {
      await store.write(
        AiSettingsNotifier.apiKeyKey,
        'sk-1234567890abcdef',
      );
      await tester.pumpWidget(wrap(const AiSettingsScreen()));
      await settle(tester);

      expect(find.textContaining('sk-1234567890abcdef'), findsNothing);
      expect(find.textContaining('sk-'), findsOneWidget);
    });

    testWidgets('接口地址填完落盘', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const AiSettingsScreen()));
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('ai-settings-base-url')),
      );
      await settle(tester, frames: 30);

      await tester.enterText(
        find.byKey(const ValueKey<String>('ai-settings-field-input')),
        'https://example.com/v1/chat/completions',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('ai-settings-field-save')),
      );
      await settle(tester, frames: 30);

      expect(
        store.snapshot[AiSettingsNotifier.baseUrlKey],
        'https://example.com/v1/chat/completions',
      );
    });
  });

  group('设置主页 · 本地数据也只剩一行入口', () {
    testWidgets('四行搬进二级页，主页只留入口与条数', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const SettingsScreen()));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('settings-local-entry')),
          findsOneWidget);
      // 旧的四行必须都不在了，否则说明有人又摊回主页了。
      expect(find.byKey(const ValueKey<String>('settings-export-json')),
          findsNothing);
      expect(find.byKey(const ValueKey<String>('settings-clear-data')),
          findsNothing);
    });

    testWidgets('点入口进本地数据页，三组都在', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const SettingsScreen()));
      await settle(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('settings-local-entry')));
      await settle(tester, frames: 40);

      expect(find.byKey(const ValueKey<String>('local-data-screen')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('local-data-export-json')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('local-data-sample-load')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('local-data-clear-data')),
          findsOneWidget);
    });
  });

  group('本地数据二级页', () {
    testWidgets('清空必须先勾选「我明白」，没勾时按钮是禁用的', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const LocalDataScreen()));
      await settle(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('local-data-clear-data')));
      await settle(tester, frames: 30);

      expect(find.byKey(const ValueKey<String>('clear-data-dialog')),
          findsOneWidget);
      FilledButton confirm() => tester.widget<FilledButton>(
            find.byKey(const ValueKey<String>('clear-data-confirm')),
          );
      expect(confirm().onPressed, isNull, reason: '没勾选时必须禁用');

      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-acknowledge')));
      await settle(tester, frames: 4);
      expect(confirm().onPressed, isNotNull);
    });

    testWidgets('示例账本没载入时，移除那行不可点', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(const LocalDataScreen()));
      await settle(tester);

      final ListTile remove = tester.widget<ListTile>(
        find.byKey(const ValueKey<String>('local-data-sample-remove')),
      );
      expect(remove.enabled, isFalse, reason: '库里没有示例数据时不该能点移除');
    });
  });

  group('清空账本 · 待确认草稿池', () {
    testWidgets('清空后池子一起清空，不留下指向已删账户的待办', (WidgetTester tester) async {
      // 先往钥匙串里塞一条草稿，模拟「有一笔还没确认」。
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          secureKeyValueStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      await container.read(captureDraftPoolProvider.notifier).park(
            const CaptureDraft(
              amountCents: 2850,
              isExpense: true,
              note: '楼下便利店',
              packageName: 'com.tencent.mm',
              rawText: '支付成功 ￥28.50',
              capturedAtMs: 1766000000000,
              accountId: 'acc-wechat',
            ),
          );
      expect(
          container.read(captureDraftPoolProvider.notifier).current.length, 1);

      await tester.pumpWidget(wrap(const LocalDataScreen()));
      await settle(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('local-data-clear-data')));
      await settle(tester, frames: 30);
      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-acknowledge')));
      await settle(tester, frames: 4);
      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-confirm')));
      await settle(tester, frames: 30);

      expect(store.snapshot[CaptureDraftPoolNotifier.storageKey], isNull,
          reason: '清空账本必须把草稿池一起清掉，否则那几条指向已删账户');
    });
  });

  group('功能搜索 · 二级页也能搜到', () {
    // 【为什么守这一条】设置页拆成二级页之后，这些功能从「主页上看得见」
    // 变成「藏在设置里两层」，搜索是唯一还平铺着它们的入口。忘了登记
    // 就会出现「明明有这页，搜不到」—— 用户只会以为功能被删了。
    NavEntry hit(String query) => kNavEntries.firstWhere(
          (NavEntry e) => e.matches(query),
          orElse: () => throw StateError('搜不到：$query'),
        );

    test('搜「导出」能到本地数据页', () {
      expect(hit('导出').id, 'local-data');
      expect(hit('清空').id, 'local-data');
    });

    test('搜「默认」能到记账默认值页', () {
      expect(hit('默认').id, 'assistant-defaults');
    });

    test('搜「apikey」能到 AI 分析页', () {
      expect(hit('apikey').id, 'ai-settings');
    });

    test('通用设置的副标题不再承诺它已经没有的东西', () {
      final NavEntry settings =
          kNavEntries.firstWhere((NavEntry e) => e.id == 'settings');
      expect(settings.subtitle, isNot(contains('导出')));
      expect(settings.subtitle, isNot(contains('清空')));
    });
  });
}
